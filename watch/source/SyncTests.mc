import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;

// Server sync tests (mise run test:watch). No network: requests go to FakeNet, which answers from a script, and the
// settings come from gConfigOverride, so the simulator's own settings and storage are never involved.

// Stands in for the server: routes["GET /v1/plan"] = [code, body], or a list of such pairs used one after the other.
(:testhelper)
class FakeNet {
    var routes as Dictionary = {};
    var sent as Array<Dictionary> = [] as Array<Dictionary>;
    var inbox as Array<Array> = [] as Array<Array>;
    var everything as Number? = null;      // answer every request with this code (network down, access refused...)
    var copy as Dictionary? = null;        // /v1/loads without a route: keeps what was sent and gives it back

    function initialize() {
    }

    function handler() as Method {
        return method(:send);
    }

    function send(url as String, params as Object?, options as Dictionary, cb as Method) as Void {
        var path = url.substring(Config.baseUrl().length(), url.length()) as String;
        var verb = options[:method] == Communications.HTTP_REQUEST_METHOD_POST ? "POST" : "GET";
        sent.add({"verb" => verb, "path" => path, "params" => params, "headers" => options[:headers], "type" => options[:responseType]});
        if (everything != null) {
            inbox.add([cb, everything, null]);
            return;
        }
        var r = routes[verb + " " + path];
        if (r == null && path.equals("/v1/loads")) {
            if (verb.equals("POST")) {
                copy = params as Dictionary;
                inbox.add([cb, 201, {"id" => 1}]);
            } else {
                var kept = copy;
                inbox.add([cb, 200, {"id" => kept == null ? null : 1, "rot" => kept == null ? null : kept["rot"],
                                     "x" => kept == null ? {} : kept["x"], "next" => null}]);
            }
            return;
        }
        if (r == null) {
            inbox.add([cb, 404, null]);
            return;
        }
        var pair = r as Array;
        if (pair[0] instanceof Array) {
            var next = (pair[0] as Array);
            pair.remove(next);
            if (pair.size() == 0) {
                pair.add(next);        // keep answering with the last one
            }
            pair = next;
        }
        inbox.add([cb, pair[0], pair[1]]);
    }

    // The real answers arrive on a fresh stack, one after the other: deliver them the same way
    // (calling back from inside send would nest the whole sync and overflow the stack).
    function pump() as Void {
        while (inbox.size() > 0) {
            var d = inbox[0] as Array;
            inbox = inbox.slice(1, inbox.size());
            (d[0] as Method).invoke(d[1], d[2]);
        }
    }

    function paths() as Array<String> {
        var out = [] as Array<String>;
        for (var i = 0; i < sent.size(); i++) {
            out.add((sent[i]["verb"] as String) + " " + (sent[i]["path"] as String));
        }
        return out;
    }
}

// Monkey C's == compares strings by reference and Test.assertEqual crashes on null.
(:testhelper)
function sameValue(a as Object?, b as Object?) as Boolean {
    return a == null ? b == null : a.equals(b);
}

(:testhelper)
function assertList(actual as Array, expected as Array) as Void {
    Test.assertEqual(actual.size(), expected.size());
    for (var i = 0; i < expected.size(); i++) {
        Test.assertEqual(actual[i], expected[i]);
    }
}

(:testhelper)
function onlineWith(net as FakeNet) as Void {
    gConfigOverride = {"serverUrl" => "http://wtfo.test/", "watchToken" => "watch-bearer",
                       "cfAccessId" => "abc.access", "cfAccessSecret" => "access-secret"};
    gSend = net.handler();
    gSync = new SyncEngine();
}

(:testhelper)
function offline() as Void {
    gConfigOverride = null;
    gSend = null;
    gSync = null;
}

// What GET /v1/plan/sessions/<id> serves: the compiled session, here the built-in one renamed.
(:testhelper)
function servedSession(id as String, name as String) as Dictionary {
    var s = Program.load(id);
    s["name"] = name;
    return s;
}

(:testhelper)
function planSummary(version as Number) as Dictionary {
    return {"version" => version, "created_at" => "2026-12-02T08:00:00Z", "note" => null, "rotation" => ["B", "A"],
            "sessions" => [{"id" => "A", "name" => "Full Body A - Nouveau"}, {"id" => "B", "name" => "Full Body B - Nouveau"}]};
}

(:testhelper)
function serverWithPlan(version as Number) as FakeNet {
    var net = new FakeNet();
    net.routes["GET /v1/plan"] = [200, planSummary(version)];
    net.routes["GET /v1/plan/sessions/A"] = [200, servedSession("A", "Full Body A - Nouveau")];
    net.routes["GET /v1/plan/sessions/B"] = [200, servedSession("B", "Full Body B - Nouveau")];
    net.routes["GET /v1/today"] = [200, {"date" => Fmt.localDate(), "plan_version" => version, "updated_at" => null, "items" => [
        {"kind" => "strength", "ref" => "next", "session" => "B", "name" => "Full Body B - Nouveau"},
        {"kind" => "run", "id" => "r1", "type" => "z2", "duration_min" => 45, "max_distance_m" => 7000, "required" => true,
         "target" => {"hr_bpm" => [130, 145], "pace_s_per_km" => [350, 370]}}
    ]}];
    net.routes["POST /v1/workouts"] = [201, {"id" => 1, "duplicate" => false}];
    return net;
}

// A server whose agenda says "next", worked out from the sessions it has received, as the Worker does.
(:testhelper)
class RotationNet extends FakeNet {
    var last as String;

    function initialize(lastReceived as String) {
        FakeNet.initialize();
        last = lastReceived;
        routes["POST /v1/workouts"] = [201, {"id" => 1, "duplicate" => false}];
    }

    function send(url as String, params as Object?, options as Dictionary, cb as Method) as Void {
        var next = {"A" => "B", "B" => "C", "C" => "A"};
        routes["GET /v1/today"] = [200, {"date" => Fmt.localDate(), "plan_version" => null, "updated_at" => null,
            "items" => [{"kind" => "strength", "ref" => "next", "session" => next[last], "name" => null}]}];
        FakeNet.send(url, params, options, cb);
        if (options[:method] == Communications.HTTP_REQUEST_METHOD_POST && url.find("/v1/workouts") != null) {
            last = (params as Dictionary)["id"] as String;
        }
    }
}

(:testhelper)
function doneSession(id as String) as Void {
    var w = new Workout(id);
    for (var i = 0; i < w.steps.size(); i++) {
        if ((w.steps[i]["t"] as String).equals("s")) {
            logReps(w, w.steps[i]["x"] as String, [8, 7]);
            break;
        }
    }
    w.finish(true);
}

// ---- settings -------------------------------------------------------------------------------

(:test)
function testSettingsBuildTheHeaders(logger as Test.Logger) as Boolean {
    setUpStore();
    gConfigOverride = {"serverUrl" => "  http://wtfo.test//\n", "watchToken" => " tok\n",
                       "cfAccessId" => "abc.access", "cfAccessSecret" => "secret"};
    Test.assertEqual(Config.baseUrl(), "http://wtfo.test");
    Test.assert(Config.ready());
    var get = Config.headers(false);
    Test.assertEqual(get["Authorization"], "Bearer tok");
    Test.assertEqual(get["CF-Access-Client-Id"], "abc.access");
    Test.assertEqual(get["CF-Access-Client-Secret"], "secret");
    Test.assert(!get.hasKey("Content-Type"));
    var post = Config.headers(true);
    Test.assertEqual(post["Content-Type"], Communications.REQUEST_CONTENT_TYPE_JSON);
    Test.assertEqual(post["CF-Access-Client-Id"], "abc.access");
    // no Access token set: the headers are simply not sent
    gConfigOverride = {"serverUrl" => "http://wtfo.test", "watchToken" => "tok", "cfAccessId" => "", "cfAccessSecret" => ""};
    var plain = Config.headers(false);
    Test.assert(!plain.hasKey("CF-Access-Client-Id"));
    Test.assert(!plain.hasKey("CF-Access-Client-Secret"));
    // each header goes out as soon as it is set
    gConfigOverride = {"serverUrl" => "http://wtfo.test", "watchToken" => "tok", "cfAccessId" => "only-id", "cfAccessSecret" => ""};
    Test.assertEqual(Config.headers(false)["CF-Access-Client-Id"], "only-id");
    Test.assert(!Config.headers(false).hasKey("CF-Access-Client-Secret"));
    offline();
    return true;
}

(:test)
function testNothingIsSentUntilTheServerIsConfigured(logger as Test.Logger) as Boolean {
    setUpStore();
    var net = new FakeNet();
    onlineWith(net);
    gConfigOverride = {"serverUrl" => "", "watchToken" => "tok"};
    Test.assert(!Config.ready());
    gConfigOverride = {"serverUrl" => "http://wtfo.test", "watchToken" => ""};
    Test.assert(!Config.ready());
    gConfigOverride = {"serverUrl" => "", "watchToken" => ""};
    syncNow();
    net.pump();
    doneSession("A");           // saving a session does not try to upload either
    Test.assertEqual(net.sent.size(), 0);
    Test.assertEqual(syncEngine().status, ST_UNCONFIGURED);
    Test.assertEqual(syncLabel(), "synchro non configuree");
    Test.assertEqual(Store.pending().size(), 1);
    offline();
    return true;
}

// ---- installing a plan ----------------------------------------------------------------------

(:test)
function testBuiltInProgramIsTheDefault(logger as Test.Logger) as Boolean {
    setUpStore();
    Test.assert(Program.version() == null);
    Test.assertEqual(Program.ids().size(), 5);
    assertList(Program.rotation(), ["A", "B", "C"]);
    Test.assertEqual(Program.load("A")["steps"].size(), 49);
    return true;
}

(:test)
function testABigSessionSurvivesStorageIntact(logger as Test.Logger) as Boolean {
    setUpStore();
    var original = Program.load("A");        // 7.5 kB of JSON: more than one stored value can hold
    Test.assert(Program.stage(5, "A", original));
    Program.commit(5, ["A"], ["Full Body A - Nouveau"], ["A"]);
    Test.assertEqual(Program.version(), 5);
    assertList(Program.ids(), ["A"]);
    Test.assertEqual(Program.nameOf("A"), "Full Body A - Nouveau");
    var back = Program.loadStored("A") as Dictionary;
    var steps = back["steps"] as Array<Dictionary>;
    var want = original["steps"] as Array<Dictionary>;
    Test.assertEqual(steps.size(), want.size());
    for (var i = 0; i < want.size(); i++) {
        Test.assert(sameValue(steps[i]["t"], want[i]["t"]));
        Test.assert(sameValue(steps[i]["n"], want[i]["n"]));
        Test.assert(sameValue(steps[i]["b"], want[i]["b"]));
    }
    Test.assertEqual((back["ex"] as Dictionary).size(), (original["ex"] as Dictionary).size());
    Test.assertEqual(((back["ex"] as Dictionary)["A.squat"] as Dictionary)["lo"], ((original["ex"] as Dictionary)["A.squat"] as Dictionary)["lo"]);
    // a workout runs from the stored copy
    var w = new Workout("A");
    Test.assertEqual(w.steps.size(), 49);
    Test.assertEqual(w.planVersion, 5);
    Test.assertEqual(w.weightOf("A.developpe-couche-halteres"), 30.0);
    return true;
}

(:test)
function testNewPlanKeepsWeightsAndHistoryAndFreesTheOldOne(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    Store.setWeight("A.squat", 82.5);
    Store.setLast("A.squat", [8, 8, 7]);
    Store.setOutcome("A.squat", "Monte", true);
    Test.assert(Program.stage(5, "A", servedSession("A", "v5")));
    Program.commit(5, ["A"], ["v5"], ["A"]);
    Test.assert(Application.Storage.getValue("ps.5.A.m") != null);
    Test.assert(Program.stage(6, "A", servedSession("A", "v6")));
    Program.commit(6, ["A"], ["v6"], ["A"]);
    Test.assertEqual(Program.nameOf("A"), "v6");
    Test.assert(Application.Storage.getValue("ps.5.A.m") == null);     // previous version freed
    Test.assert(Application.Storage.getValue("ps.5.A.s0") == null);
    Test.assert(Application.Storage.getValue("ps.5.A.e0") == null);
    Test.assertEqual(Store.getWeight("A.squat", 0.0), 82.5);
    assertList(Store.getLast("A.squat"), [8, 8, 7]);
    Test.assertEqual(Store.getHint("A.squat"), "Monte");
    Test.assert(Store.valuesOf("A.squat")["p"] == true);
    Test.assertEqual(Store.historyCount(), 1);
    Test.assert(Store.getHistory(0) != null);
    return true;
}

(:test)
function testAMalformedSessionIsRefusedAndLeavesNothing(logger as Test.Logger) as Boolean {
    setUpStore();
    var broken = servedSession("A", "x");
    broken.remove("ex");
    Test.assert(!Program.stage(9, "A", broken));
    Test.assert(!Program.stage(9, "A", {"name" => "x", "ex" => {}, "steps" => []}));
    Test.assert(!Program.stage(9, "A", {"name" => "x", "ex" => {}, "steps" => "no"}));
    Test.assert(Application.Storage.getValue("ps.9.A.m") == null);
    Test.assert(Application.Storage.getValue("ps.9.A.s0") == null);
    Test.assert(Program.version() == null);
    return true;
}

(:test)
function testAnInterruptedDownloadIsCleanedUpNextTime(logger as Test.Logger) as Boolean {
    setUpStore();
    Program.beginStage(5, ["A", "B"]);
    Test.assert(Program.stage(5, "A", servedSession("A", "v5")));     // the app dies before B and the commit
    Test.assert(Application.Storage.getValue("ps.5.A.m") != null);
    Test.assert(Program.version() == null);                            // not in force
    Program.beginStage(6, ["A", "B"]);                                 // next sync
    Test.assert(Application.Storage.getValue("ps.5.A.m") == null);
    Test.assert(Application.Storage.getValue("ps.5.A.s0") == null);
    return true;
}

// ---- full sync ------------------------------------------------------------------------------

(:test)
function testFullSyncInstallsThePlanShowsTodayAndUploads(logger as Test.Logger) as Boolean {
    setUpStore();
    Store.setWeight("A.squat", 82.5);
    doneSession("A");                       // finished before the watch could sync
    var net = serverWithPlan(7);
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/plan/sessions/A", "GET /v1/plan/sessions/B", "POST /v1/workouts", "GET /v1/today", "GET /v1/today/run.fit", "POST /v1/loads", "GET /v1/loads"]);
    // the plan is now the server's
    Test.assertEqual(Program.version(), 7);
    assertList(Program.ids(), ["A", "B"]);
    assertList(Program.rotation(), ["B", "A"]);
    Test.assertEqual(Program.nameOf("B"), "Full Body B - Nouveau");
    Test.assertEqual(new Workout("B").steps.size(), 48);
    // today's agenda
    var date = Fmt.localDate();
    Test.assertEqual(net.sent[4]["params"]["date"], date);
    var items = Today.items(date) as Array<Dictionary>;
    Test.assertEqual(items.size(), 2);
    Test.assertEqual(Today.session(items), "B");
    Test.assertEqual(sessionToDo(), "B");
    // the saved session went up, with the body the server expects
    var body = net.sent[3]["params"] as Dictionary;
    Test.assertEqual(body["id"], "A");
    Test.assertEqual((body["sets"] as Array).size(), 2);
    Test.assertEqual(Store.pending().size(), 0);
    Test.assertEqual(Store.historyCount(), 1);
    // every request carried the bearer and the Access token
    for (var i = 0; i < net.sent.size(); i++) {
        var h = net.sent[i]["headers"] as Dictionary;
        Test.assertEqual(h["Authorization"], "Bearer watch-bearer");
        Test.assertEqual(h["CF-Access-Client-Id"], "abc.access");
        Test.assertEqual(h["CF-Access-Client-Secret"], "access-secret");
    }
    Test.assertEqual(syncEngine().status, ST_OK);
    Test.assertEqual(syncLabel(), "synchro ok - plan 7");
    Test.assertEqual(Store.getWeight("A.squat", 0.0), 82.5);
    offline();
    return true;
}

// Intent (WOTF-103): the sync that uploads a session saved earlier offers the one that follows it.
(:test)
function testTheSyncThatUploadsASessionOffersTheOneThatFollows(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");                        // saved offline: the server's last session is still C
    var net = new RotationNet("C");
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assertEqual(Store.pending().size(), 0);
    Test.assertEqual(Today.session(Today.items(Fmt.localDate())), "B");
    Test.assertEqual(sessionToDo(), "B");
    offline();
    return true;
}

// Intent (WOTF-103): with the uploads first, a record that does not go through still leaves the day's agenda
// refreshed, and the copy of the loads does not go up ahead of it.
(:test)
function testAFailedUploadStillRefreshesTodaysAgenda(logger as Test.Logger) as Boolean {
    var codes = [500, -300];                 // the server fails, the request times out
    var status = [ST_ERROR, ST_OFFLINE];
    for (var i = 0; i < codes.size(); i++) {
        setUpStore();
        doneSession("A");
        var net = serverWithPlan(7);
        net.routes["GET /v1/plan"] = [404, null];
        net.routes["POST /v1/workouts"] = [codes[i], null];
        onlineWith(net);
        syncNow();
        net.pump();
        assertList(net.paths(), ["GET /v1/plan", "POST /v1/workouts", "GET /v1/today", "GET /v1/today/run.fit"]);
        Test.assertEqual((Today.items(Fmt.localDate()) as Array).size(), 2);
        Test.assertEqual(Store.pending().size(), 1);
        Test.assertEqual(syncEngine().status, status[i]);
        Test.assert(!syncEngine().running);
        offline();
    }
    return true;
}

(:test)
function testSamePlanVersionIsNotDownloadedAgain(logger as Test.Logger) as Boolean {
    setUpStore();
    var net = serverWithPlan(7);
    onlineWith(net);
    syncNow();
    net.pump();
    net.sent = [] as Array<Dictionary>;
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit"]);
    // a newer version replaces it, all sessions or none
    net.routes["GET /v1/plan"] = [200, planSummary(8)];
    net.sent = [] as Array<Dictionary>;
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/plan/sessions/A", "GET /v1/plan/sessions/B", "GET /v1/today", "GET /v1/today/run.fit"]);
    Test.assertEqual(Program.version(), 8);
    Test.assert(Application.Storage.getValue("ps.7.A.m") == null);
    offline();
    return true;
}

(:test)
function testOfflineKeepsTheBuiltInProgramAndEverythingSaved(logger as Test.Logger) as Boolean {
    setUpStore();
    Store.setWeight("A.squat", 82.5);
    doneSession("A");
    var net = new FakeNet();
    net.everything = -104;                   // phone out of reach
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assertEqual(net.sent.size(), 1);    // no point trying the rest
    Test.assertEqual(syncEngine().status, ST_OFFLINE);
    Test.assert(!syncEngine().running);
    Test.assertEqual(syncLabel(), "hors ligne - 1 a envoyer");
    Test.assert(Program.version() == null);
    Test.assertEqual(Program.ids().size(), 5);
    Test.assertEqual(sessionToDo(), "B");    // the rotation moved on after A
    Test.assertEqual(new Workout("B").steps.size(), 48);
    Test.assertEqual(Store.pending().size(), 1);
    Test.assertEqual(Store.getWeight("A.squat", 0.0), 82.5);
    // back online: the waiting record goes up
    var up = serverWithPlan(7);
    onlineWith(up);
    syncNow();
    up.pump();
    Test.assertEqual(Store.pending().size(), 0);
    offline();
    return true;
}

(:test)
function testAccessRefusedStopsAndSaysSo(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    var net = new FakeNet();
    net.everything = 403;
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assertEqual(net.sent.size(), 1);
    Test.assertEqual(syncEngine().status, ST_DENIED);
    Test.assertEqual(syncLabel(), "acces refuse - 1 a envoyer");
    net.everything = -400;                   // an Access login page is not JSON
    syncNow();
    net.pump();
    Test.assertEqual(syncEngine().status, ST_BAD_REPLY);
    offline();
    return true;
}

(:test)
function testAHalfDownloadedPlanIsDroppedAndTheRestStillRuns(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    var net = serverWithPlan(8);
    net.routes["GET /v1/plan/sessions/B"] = [500, null];
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/plan/sessions/A", "GET /v1/plan/sessions/B", "POST /v1/workouts", "GET /v1/today", "GET /v1/today/run.fit", "POST /v1/loads", "GET /v1/loads"]);
    Test.assert(Program.version() == null);                              // still the built-in program
    Test.assert(Application.Storage.getValue("ps.8.A.m") == null);       // nothing half-installed left
    Test.assert(Application.Storage.getValue("pg") == null);
    Test.assertEqual(syncEngine().status, ST_ERROR);
    Test.assertEqual(Store.pending().size(), 0);                         // uploads were not held back
    offline();
    return true;
}

(:test)
function testNoPlanOnTheServerYetIsNotAnError(logger as Test.Logger) as Boolean {
    setUpStore();
    var net = serverWithPlan(7);
    net.routes["GET /v1/plan"] = [404, {"error" => "no plan yet"}];
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit"]);
    Test.assertEqual(syncEngine().status, ST_OK);
    Test.assert(Program.version() == null);
    offline();
    return true;
}

(:test)
function testAPlanWithUnsafeOrInconsistentIdsIsRefused(logger as Test.Logger) as Boolean {
    setUpStore();
    var net = serverWithPlan(7);
    net.routes["GET /v1/plan"] = [200, {"version" => 7, "rotation" => ["A"], "sessions" => [{"id" => "../x", "name" => "n"}]}];
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit"]);
    net.routes["GET /v1/plan"] = [200, {"version" => 7, "rotation" => ["Z"], "sessions" => [{"id" => "A", "name" => "n"}]}];
    net.sent = [] as Array<Dictionary>;
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit"]);
    Test.assert(Program.version() == null);
    offline();
    return true;
}

// ---- today on the home screen -----------------------------------------------------------------

(:test)
function testTodaysItemsAreShownInFrench(logger as Test.Logger) as Boolean {
    setUpStore();
    var date = Fmt.localDate();
    Today.save(date, 7, null, [
        {"kind" => "strength", "ref" => "next", "session" => "B", "name" => "Full Body B - x"},
        {"kind" => "run", "id" => "r", "type" => "z2", "duration_min" => 45, "max_distance_m" => 7000, "required" => true,
         "steps" => [{"huge" => "interval steps are not kept"}], "target" => {"hr_bpm" => [130, 145], "pace_s_per_km" => [370, 350]}},
        {"kind" => "run", "type" => "long", "distance_m" => 12500},
        {"kind" => "cardio", "modality" => "indoor-bike", "duration_min" => 30, "target" => {"zone" => 2}},
        {"kind" => "cardio", "modality" => "skierg", "name" => "SkiErg facile", "duration_min" => 20, "target" => {"hr_bpm" => [120, 140]}},
        {"kind" => "cardio", "modality" => "swim", "duration_min" => 30},
        {"kind" => "swim", "x" => 1}
    ]);
    var items = Today.items(date) as Array<Dictionary>;
    Test.assertEqual(items.size(), 6);                       // the unknown kind is dropped
    Test.assert(!items[1].hasKey("steps"));
    Test.assertEqual(Today.session(items), "B");
    var extra = Today.cardio(items);
    Test.assertEqual(extra.size(), 5);
    assertList(Today.describe(extra[0]), ["Course Z2 45 min", "FC 130-145  max 7 km"]);
    assertList(Today.describe(extra[1]), ["Course sortie longue 12.5 km", ""]);
    assertList(Today.describe(extra[2]), ["Velo salle 30 min", "zone 2"]);
    assertList(Today.describe(extra[3]), ["SkiErg facile 20 min", "FC 120-140"]);
    assertList(Today.describe(extra[4]), ["Natation 30 min", ""]);
    // an answer for another day is not today's
    Test.assert(Today.items("2000-01-01") == null);
    return true;
}

(:test)
function testTodaysSessionUnknownToTheWatchIsIgnored(logger as Test.Logger) as Boolean {
    setUpStore();
    var date = Fmt.localDate();
    Today.save(date, 7, null, [{"kind" => "strength", "ref" => "Z9", "session" => "Z9", "name" => null}]);
    Test.assert(Today.session(Today.items(date)) == null);
    Test.assertEqual(sessionToDo(), "A");                    // falls back to the rotation
    Today.save(date, 7, null, []);
    Test.assertEqual(sessionToDo(), "A");
    Today.save(date, 7, null, [{"kind" => "strength", "ref" => "S1", "session" => "S1", "name" => "x"}]);
    Test.assertEqual(sessionToDo(), "S1");
    return true;
}

// ---- uploads ----------------------------------------------------------------------------------

(:test)
function testSavingASessionUploadsIt(logger as Test.Logger) as Boolean {
    setUpStore();
    var net = serverWithPlan(7);
    onlineWith(net);
    syncNow();                                // installs plan 7
    net.pump();
    net.sent = [] as Array<Dictionary>;
    var w = new Workout("A");
    w.setWeight("A.squat", 80.0);
    logReps(w, "A.squat", [8, 7]);
    w.finish(true);
    net.pump();
    assertList(net.paths(), ["POST /v1/workouts", "POST /v1/loads", "GET /v1/loads"]);
    var body = net.sent[0]["params"] as Dictionary;
    Test.assertEqual(body["id"], "A");
    Test.assertEqual(body["start"], w.startEpoch);
    Test.assertEqual(body["plan_version"], 7);
    var sets = body["sets"] as Array<Dictionary>;
    Test.assertEqual(sets[0]["k"], "A.squat");
    Test.assertEqual(sets[0]["r"], 8);
    Test.assertEqual(sets[0]["w"], 80.0);
    Test.assertEqual(Store.pending().size(), 0);
    Test.assertEqual(syncEngine().status, ST_OK);
    offline();
    return true;
}

(:test)
function testRecordsOfTheBuiltInProgramHaveNoPlanVersion(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    Test.assert(!(Store.getHistory(0) as Dictionary).hasKey("plan_version"));
    return true;
}

(:test)
function testAFailedUploadIsKeptAndRetried(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    doneSession("B");
    var net = new FakeNet();
    net.routes["POST /v1/workouts"] = [500, null];
    onlineWith(net);
    syncAfterSave();
    net.pump();
    Test.assertEqual(net.sent.size(), 1);                    // stops at the first failure, order is kept
    assertList(Store.pending(), [0, 1]);
    Test.assertEqual(syncLabel(), "erreur serveur - 2 a envoyer");
    net.routes["POST /v1/workouts"] = [[200, {"id" => 1, "duplicate" => true}], [201, {"id" => 2, "duplicate" => false}]];
    net.sent = [] as Array<Dictionary>;
    syncAfterSave();
    net.pump();
    assertList(net.paths(), ["POST /v1/workouts", "POST /v1/workouts", "POST /v1/loads", "GET /v1/loads"]);
    Test.assertEqual((net.sent[0]["params"] as Dictionary)["id"], "A");
    Test.assertEqual((net.sent[1]["params"] as Dictionary)["id"], "B");
    Test.assertEqual(Store.pending().size(), 0);              // a duplicate (200) counts as delivered
    Test.assertEqual(syncLabel(), "synchro ok");
    Test.assertEqual(Store.historyCount(), 2);
    offline();
    return true;
}

(:test)
function testARecordTheServerRefusesDoesNotBlockTheOthers(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    doneSession("B");
    var net = new FakeNet();
    net.routes["POST /v1/workouts"] = [[400, {"error" => "sets[0].r must be an integer"}], [201, {"id" => 2, "duplicate" => false}]];
    onlineWith(net);
    syncAfterSave();
    net.pump();
    assertList(net.paths(), ["POST /v1/workouts", "POST /v1/workouts", "POST /v1/loads", "GET /v1/loads"]);
    Test.assertEqual(Store.pending().size(), 0);
    Test.assert(Store.getHistory(0) != null);                 // still on the watch
    Test.assertEqual(syncEngine().status, ST_ERROR);
    offline();
    return true;
}

(:test)
function testAnAnswerThatIsNotAboutTheRecordKeepsItQueued(logger as Test.Logger) as Boolean {
    setUpStore();
    doneSession("A");
    var net = new FakeNet();
    onlineWith(net);
    var codes = [404, 405, 429, 502, 408];     // wrong URL, proxy trouble, rate limit: the record is fine
    for (var i = 0; i < codes.size(); i++) {
        net.routes["POST /v1/workouts"] = [codes[i], null];
        syncAfterSave();
        net.pump();
        Test.assertEqual(Store.pending().size(), 1);
    }
    net.routes["POST /v1/workouts"] = [201, {"id" => 1, "duplicate" => false}];
    syncAfterSave();
    net.pump();
    Test.assertEqual(Store.pending().size(), 0);
    offline();
    return true;
}

(:test)
function testHistoryFromBeforeSyncExistedIsUploadedOnce(logger as Test.Logger) as Boolean {
    setUpStore();
    // what an older build left behind: records and a count, no upload queue
    Application.Storage.setValue("hist.0", {"id" => "A", "start" => 1764000000, "dur" => 2900, "sets" => [{"k" => "A.squat", "r" => 8, "rd" => 1, "w" => 80.0}]});
    Application.Storage.setValue("hist.1", {"id" => "B", "start" => 1764200000, "dur" => 2800, "sets" => []});
    Application.Storage.setValue("hn", 2);
    assertList(Store.pending(), [0, 1]);
    var net = new FakeNet();
    net.routes["POST /v1/workouts"] = [201, {"id" => 1, "duplicate" => false}];
    onlineWith(net);
    syncAfterSave();
    net.pump();
    Test.assertEqual(net.sent.size(), 2);
    Test.assertEqual(Store.pending().size(), 0);
    Test.assertEqual(Store.historyCount(), 2);
    doneSession("C");                                         // a new record joins an empty queue
    Test.assertEqual(Store.historyCount(), 3);
    offline();
    return true;
}

// Intent (WOTF-10 fix): an empty saved setting falls back to the value built into the app, a saved one still wins.
(:test)
function testAnEmptySavedSettingFallsBackToTheBuiltInValue(logger as Test.Logger) as Boolean {
    setUpStore();
    gBuiltInOverride = {"serverUrl" => "http://built-in.test/", "watchToken" => "built-in-token",
        "cfAccessId" => "built-in-id", "cfAccessSecret" => "built-in-secret"};
    gConfigOverride = {"serverUrl" => "  ", "watchToken" => "", "cfAccessId" => "", "cfAccessSecret" => ""};
    Test.assertEqual(Config.baseUrl(), "http://built-in.test");
    Test.assert(Config.ready());
    Test.assertEqual(Config.headers(false)["Authorization"], "Bearer built-in-token");
    Test.assertEqual(Config.headers(false)["CF-Access-Client-Id"], "built-in-id");
    Test.assertEqual(Config.headers(false)["CF-Access-Client-Secret"], "built-in-secret");
    gConfigOverride = {"serverUrl" => "http://saved.test", "watchToken" => "saved-token", "cfAccessId" => "", "cfAccessSecret" => ""};
    Test.assertEqual(Config.baseUrl(), "http://saved.test");
    Test.assertEqual(Config.get(Config.WATCH_TOKEN), "saved-token");
    offline();
    return true;
}
