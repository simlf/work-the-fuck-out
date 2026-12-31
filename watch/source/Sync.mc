import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Talking to the server (the Worker in backend/). Everything here is best effort: any failure leaves
// the watch exactly as it was, running the program it already has.
//
// One full sync, on app start and on demand, runs these requests one after the other:
//   GET  /v1/plan                    version, rotation, session ids and names
//   GET  /v1/plan/sessions/<id>      only when the version differs from the installed one (all or none)
//   POST /v1/workouts                every history record the server has not confirmed yet
//   GET  /v1/today?date=<local date> today's agenda items. After the uploads: the server works out an item that
//                                    says "next" from the sessions it has received
//   GET  /v1/today/run.fit?date=...  only when that day holds a run: its workout file (RunFile.mc)
//   POST /v1/loads                   the copy of the working loads (Loads.mc), then
//   GET  /v1/loads?id=...&offset=... that copy read back page by page, to compare every value
// An app that started empty reads GET /v1/loads before all of this and takes the copy back; until then it
// sends none. After a saved session only the uploads and the copy run. The server ignores a repeated upload (same session,
// same start), so a record whose answer was lost on the way is simply sent again.
const ST_IDLE = 0;
const ST_SYNCING = 1;
const ST_OK = 2;
const ST_OFFLINE = 3;
const ST_DENIED = 4;
const ST_ERROR = 5;
const ST_UNCONFIGURED = 6;
const ST_BAD_REPLY = 7;

// Test hook: when set, requests go here instead of Communications.makeWebRequest.
var gSend as Method? = null;
var gSync as SyncEngine? = null;
// True from the start of a session to its saving or discard.
var gInSession as Boolean = false;

function syncEngine() as SyncEngine {
    if (gSync == null) {
        gSync = new SyncEngine();
    }
    return gSync as SyncEngine;
}

// App start, "Synchro" menu entry, settings changed.
function syncNow() as Void {
    syncEngine().start();
}

// After a session was saved: upload it (and anything still waiting).
function syncAfterSave() as Void {
    syncEngine().flush();
}

// Whether there are loads still to be taken back. Without a server configured there is nothing to wait for, except
// in the beta: it starts with no access of its own and gets it from the cable-installed app.
function loadsMissing() as Boolean {
    return Loads.pending() && (Config.ready() || Beta.version() > 0);
}

// The home screen's line about the loads, as [color, text], or null when there is nothing to say.
function loadsLine() as Array? {
    if (Loads.pending()) {
        return loadsMissing() ? [Graphics.COLOR_YELLOW, "Charges a recuperer"] : null;
    }
    var check = syncEngine().check;
    if (check == null) {
        return null;
    }
    var count = check[0].toString() + "/" + check[1].toString();
    return check[0] == check[1] ? [Graphics.COLOR_GREEN, "Charges " + count + " ok"]
        : [Graphics.COLOR_RED, "Charges " + count + " differentes"];
}

// One line for the home screen: how the last sync went and what is still waiting.
function syncLabel() as String {
    var e = syncEngine();
    var waiting = Store.pending().size();
    var text = "";
    if (e.status == ST_SYNCING) {
        text = "synchro...";
    } else if (e.status == ST_OK) {
        var v = Program.version();
        text = v == null ? "synchro ok" : "synchro ok - plan " + v.toString();
    } else if (e.status == ST_OFFLINE) {
        text = "hors ligne";
    } else if (e.status == ST_DENIED) {
        text = "acces refuse";
    } else if (e.status == ST_ERROR) {
        text = "erreur serveur";
    } else if (e.status == ST_BAD_REPLY) {
        text = "reponse invalide";
    } else if (e.status == ST_UNCONFIGURED) {
        return "synchro non configuree";
    }
    if (waiting > 0 && Config.ready()) {
        text = text.length() == 0 ? waiting.toString() + " a envoyer" : text + " - " + waiting.toString() + " a envoyer";
    }
    return text;
}

// Lab build only: one line per answer in the simulator console. Never prints headers, tokens or bodies.
(:nolab)
function trace(what as String) as Void {}

(:lab)
function trace(what as String) as Void {
    System.println("sync: " + what);
}

class SyncEngine {
    var running as Boolean = false;
    var status as Number = ST_IDLE;
    var failure as Number = ST_OK;     // first problem met during this run
    var again as Boolean = false;      // a session was saved while a run was in progress
    var date as String = "";
    // plan download
    var newVer as Number = 0;
    var newIds as Array<String> = [] as Array<String>;
    var newNames as Array<String> = [] as Array<String>;
    var newRot as Array<String> = [] as Array<String>;
    var nextIdx as Number = 0;
    // upload in progress
    var sending as Number = -1;
    // copy of the loads
    var full as Boolean = false;          // this run began as a full sync
    var sentCopy as Dictionary? = null;   // being read back; null while taking the loads back
    var copyId as Number? = null;
    var readCopy as Dictionary = {};
    var readOffset as Number = 0;
    var check as Array<Number>? = null;   // [matching values, values] of the last copy read back

    function start() as Void {
        if (running) {
            return;
        }
        if (!Config.ready()) {
            status = ST_UNCONFIGURED;
            WatchUi.requestUpdate();
            return;
        }
        begin();
        full = true;
        RunFile.prune(Fmt.localDate());
        if (Loads.pending()) {
            takeBack();
        } else {
            getPlan();
        }
    }

    function getPlan() as Void {
        call(Communications.HTTP_REQUEST_METHOD_GET, "/v1/plan", {}, method(:onPlan));
    }

    function flush() as Void {
        if (!Config.ready()) {
            return;
        }
        if (running) {
            again = true;
            return;
        }
        begin();
        full = false;
        if (Loads.pending()) {
            takeBack();
        } else {
            sendNext();
        }
    }

    function begin() as Void {
        running = true;
        failure = ST_OK;
        again = false;
        check = null;
        status = ST_SYNCING;
        WatchUi.requestUpdate();
    }

    function finish() as Void {
        running = false;
        status = failure;
        WatchUi.requestUpdate();
        if (again) {
            flush();
        }
    }

    function call(verb as Communications.HttpRequestMethod, path as String, params as Dictionary or String or Null, cb as Method) as Void {
        try {
            request(verb, path, params, Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON, cb);
        } catch (e) {
            note(0);
            finish();
        }
    }

    function request(verb as Communications.HttpRequestMethod, path as String, params as Dictionary or String or Null,
            type as Communications.HttpResponseContentType, cb as Method) as Void {
        var url = Config.baseUrl() + path;
        var options = {
            :method => verb,
            :headers => Config.headers(verb == Communications.HTTP_REQUEST_METHOD_POST),
            :responseType => type
        };
        var send = gSend;
        if (send != null) {
            send.invoke(url, params, options, cb);
        } else {
            Communications.makeWebRequest(url, params, options, cb);
        }
    }

    // Records the first problem of the run; true when going on is pointless (no network, access refused).
    function note(code as Number) as Boolean {
        var st = ST_ERROR;
        if (code == 401 || code == 403) {
            st = ST_DENIED;
        } else if (code == -400 || code == -402) {
            st = ST_BAD_REPLY;   // the answer was not JSON (an Access login page, say) or too big
        } else if (code <= 0) {
            st = ST_OFFLINE;
        }
        if (failure == ST_OK) {
            failure = st;
        }
        return code <= 0 || code == 401 || code == 403;
    }

    // ---- plan ---------------------------------------------------------------------------------

    function onPlan(code as Number, data as Dictionary or String or Null) as Void {
        trace("plan -> " + code.toString());
        if (code == 404) {
            // no plan on the server yet: keep the built-in program
            sendNext();
            return;
        }
        if (code != 200 || !(data instanceof Dictionary)) {
            if (note(code)) {
                finish();
            } else {
                sendNext();
            }
            return;
        }
        if (!readPlan(data as Dictionary)) {
            note(1);
            sendNext();
            return;
        }
        if (Program.version() == newVer) {
            sendNext();
            return;
        }
        Program.beginStage(newVer, newIds);
        nextIdx = 0;
        getSession();
    }

    // Keeps version, ids, names and rotation of a plan summary when they make sense.
    function readPlan(plan as Dictionary) as Boolean {
        var v = plan["version"];
        var list = plan["sessions"];
        var rot = plan["rotation"];
        if (!(v instanceof Number) || !(list instanceof Array) || !(rot instanceof Array) || (list as Array).size() == 0) {
            return false;
        }
        newVer = v as Number;
        newIds = [] as Array<String>;
        newNames = [] as Array<String>;
        newRot = [] as Array<String>;
        for (var i = 0; i < (list as Array).size(); i++) {
            var s = (list as Array)[i];
            if (!(s instanceof Dictionary) || !((s as Dictionary)["id"] instanceof String) || !((s as Dictionary)["name"] instanceof String)
                    || !safeId((s as Dictionary)["id"] as String)) {
                return false;
            }
            newIds.add((s as Dictionary)["id"] as String);
            newNames.add((s as Dictionary)["name"] as String);
        }
        for (var i = 0; i < (rot as Array).size(); i++) {
            var r = (rot as Array)[i];
            if (!(r instanceof String) || !listHas(newIds, r as String)) {
                return false;
            }
            newRot.add(r as String);
        }
        return newRot.size() > 0;
    }

    function listHas(list as Array<String>, id as String) as Boolean {
        for (var i = 0; i < list.size(); i++) {
            if (list[i].equals(id)) {
                return true;
            }
        }
        return false;
    }

    // Session ids go in a URL and in storage keys: letters, digits, - and _ only.
    function safeId(id as String) as Boolean {
        var ok = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        if (id.length() == 0 || id.length() > 16) {
            return false;
        }
        for (var i = 0; i < id.length(); i++) {
            if (ok.find(id.substring(i, i + 1) as String) == null) {
                return false;
            }
        }
        return true;
    }

    function getSession() as Void {
        if (nextIdx >= newIds.size()) {
            // every session is in storage: switch plan in one write
            Program.commit(newVer, newIds, newNames, newRot);
            sendNext();
            return;
        }
        call(Communications.HTTP_REQUEST_METHOD_GET, "/v1/plan/sessions/" + newIds[nextIdx], {}, method(:onSession));
    }

    function onSession(code as Number, data as Dictionary or String or Null) as Void {
        trace("session -> " + code.toString());
        if (code == 200 && data instanceof Dictionary && Program.stage(newVer, newIds[nextIdx], data as Dictionary)) {
            nextIdx += 1;
            getSession();
            return;
        }
        // all or nothing: a half-downloaded plan is dropped and the previous program stays
        Program.discardStage();
        if (code == 200) {
            note(1);
            sendNext();
        } else if (note(code)) {
            finish();
        } else {
            sendNext();
        }
    }

    // ---- today --------------------------------------------------------------------------------

    function getToday() as Void {
        date = Fmt.localDate();
        call(Communications.HTTP_REQUEST_METHOD_GET, "/v1/today", {"date" => date}, method(:onToday));
    }

    function onToday(code as Number, data as Dictionary or String or Null) as Void {
        trace("today -> " + code.toString());
        if (code == 200 && data instanceof Dictionary && (data as Dictionary)["items"] instanceof Array) {
            var pv = (data as Dictionary)["plan_version"];
            Today.save(date, pv instanceof Number ? pv as Number : null, (data as Dictionary)["updated_at"],
                (data as Dictionary)["items"] as Array);
            WatchUi.requestUpdate();
            if (Today.run(Today.items(date)) != null) {
                getRunFile();
                return;
            }
        } else if (note(code == 200 ? 1 : code)) {
            finish();
            return;
        }
        finishWithCopy();
    }

    // A run without its file is only missing its one-press start: no answer here counts against the sync.
    function getRunFile() as Void {
        try {
            request(Communications.HTTP_REQUEST_METHOD_GET, "/v1/today/run.fit", {"date" => date},
                Communications.HTTP_RESPONSE_CONTENT_TYPE_FIT, method(:onRunFile));
        } catch (e) {
            trace("run file request refused");
            finishWithCopy();
        }
    }

    function onRunFile(code as Number, data) as Void {
        trace("run file -> " + code.toString());
        // Only an answer saying there is no file drops the one already kept: after any other failure it stays, and
        // RunFile offers it only while the day's agenda is the one it was downloaded for.
        if (code == 200 || code == 404) {
            RunFile.forget();
        }
        if (code == 200) {
            RunFile.keep(date, Today.updatedAt(date), data);
        }
        WatchUi.requestUpdate();
        finishWithCopy();
    }

    // ---- uploads ------------------------------------------------------------------------------

    function sendNext() as Void {
        var q = Store.pending();
        if (q.size() == 0) {
            afterUploads();
            return;
        }
        sending = q[0];
        var rec = Store.getHistory(sending);
        if (rec == null) {
            Store.markDone(sending);
            sendNext();
            return;
        }
        try {
            request(Communications.HTTP_REQUEST_METHOD_POST, "/v1/workouts", rec,
                Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON, method(:onSent));
        } catch (e) {
            onSent(0, null);
        }
    }

    function onSent(code as Number, data as Dictionary or String or Null) as Void {
        trace("upload -> " + code.toString());
        if (code == 200 || code == 201) {
            // 200 = the server already had it
            Store.markDone(sending);
            sendNext();
            return;
        }
        if (code == 400 || code == 413 || code == 422) {
            // the server read the record and refused it for good: do not block the ones behind it
            // (it stays in the watch's history). Any other answer (404 from a wrong URL, 5xx, 429...)
            // says nothing about the record itself, so it is kept and retried.
            Store.markDone(sending);
            note(code);
            sendNext();
            return;
        }
        note(code);
        afterUploads();
    }

    // Also after a failed upload: a record that never goes through must not keep the agenda from the watch.
    function afterUploads() as Void {
        if (full) {
            getToday();
        } else {
            finishWithCopy();
        }
    }

    // ---- the copy of the loads ----------------------------------------------------------------

    function takeBack() as Void {
        sentCopy = null;
        copyId = null;
        readFrom(0);
    }

    // The copy never goes up ahead of a record still waiting (its upload failed, or it was saved during this run).
    function finishWithCopy() as Void {
        if (Store.pending().size() > 0) {
            finish();
        } else {
            sendCopy();
        }
    }

    function sendCopy() as Void {
        var copy = Loads.pending() ? null : Loads.snapshot();
        if (copy == null || Loads.isBlank(copy)) {
            finish();
            return;
        }
        sentCopy = copy;
        call(Communications.HTTP_REQUEST_METHOD_POST, "/v1/loads", copy, method(:onStored));
    }

    function onStored(code as Number, data as Dictionary or String or Null) as Void {
        trace("copy -> " + code.toString());
        if ((code == 200 || code == 201) && data instanceof Dictionary && (data as Dictionary)["id"] instanceof Number) {
            copyId = (data as Dictionary)["id"] as Number;
            readFrom(0);
            return;
        }
        note(code == 200 || code == 201 ? 1 : code);
        finish();
    }

    function readFrom(offset as Number) as Void {
        if (offset == 0) {
            readCopy = {"x" => {}};
        }
        readOffset = offset;
        var params = {"offset" => offset};
        if (copyId != null) {
            params["id"] = copyId;
        }
        call(Communications.HTTP_REQUEST_METHOD_GET, "/v1/loads", params, method(:onCopy));
    }

    function onCopy(code as Number, data as Dictionary or String or Null) as Void {
        trace("loads -> " + code.toString());
        if (code != 200 || !(data instanceof Dictionary) || !Loads.readable(data as Dictionary)) {
            var stop = note(code == 200 ? 1 : code);
            if (stop || sentCopy != null) {
                finish();
            } else {
                afterTakeBack();   // the loads stay pending; the rest of the sync still runs
            }
            return;
        }
        var page = data as Dictionary;
        var x = page["x"] as Dictionary;
        var keys = x.keys();
        var into = readCopy["x"] as Dictionary;
        for (var i = 0; i < keys.size(); i++) {
            into[keys[i]] = x[keys[i]];
        }
        if (page["rot"] != null) {
            readCopy["rot"] = page["rot"];
        }
        if (page["id"] instanceof Number) {
            copyId = page["id"] as Number;
        }
        var next = page["next"];
        if (next instanceof Number && (next as Number) > readOffset) {
            readFrom(next as Number);
            return;
        }
        var sent = sentCopy;
        if (sent != null) {
            check = Loads.compare(sent, readCopy);
            trace("loads match " + check[0].toString() + "/" + check[1].toString());
            finish();
            return;
        }
        // A session on screen holds the weights it started with and would save over what is written now.
        if (!gInSession) {
            Loads.restore(readCopy);
            trace("loads taken back: " + keys.size().toString() + " exercises in the last page");
        }
        afterTakeBack();
    }

    function afterTakeBack() as Void {
        if (full) {
            getPlan();
        } else {
            sendNext();
        }
    }
}
