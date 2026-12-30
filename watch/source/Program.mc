import Toybox.Application;
import Toybox.Lang;

// The program the watch runs: the built-in one (compiled in, ProgramIndex) until a plan has been
// downloaded from the server, then that plan. A downloaded plan only replaces sessions, names and
// rotation: working weights, last reps, hints and history live under other storage keys and are
// never touched here.
//
// A stored value is capped around 8 kB, and a session is 7+ kB, so a session is split in chunks:
//   ps.<version>.<id>.s<n>  chunk of STEP_CHUNK steps
//   ps.<version>.<id>.e<n>  chunk of EX_CHUNK exercises
//   ps.<version>.<id>.m     [name, step chunks, exercise chunks], written last = session is complete
// The plan in force is the single value "plan" {v, i (ids), n (names), r (rotation)}, so installing a
// new plan is one atomic write; the previous version's chunks are deleted after it.
module Program {
    const STEP_CHUNK = 12;
    const EX_CHUNK = 6;
    const MAX_CHUNKS = 16;

    function plan() as Dictionary? {
        var p = Application.Storage.getValue("plan");
        return p instanceof Dictionary ? p as Dictionary : null;
    }

    // Version of the installed server plan, null while the built-in program is in use.
    function version() as Number? {
        var p = plan();
        return p != null && p["v"] instanceof Number ? p["v"] as Number : null;
    }

    function listOf(key as String, fallback as Array<String>) as Array<String> {
        var p = plan();
        if (p != null && p[key] instanceof Array) {
            return p[key] as Array<String>;
        }
        return fallback;
    }

    function ids() as Array<String> {
        return listOf("i", ProgramIndex.IDS);
    }

    function names() as Array<String> {
        return listOf("n", ProgramIndex.NAMES);
    }

    function rotation() as Array<String> {
        var r = listOf("r", ProgramIndex.ROTATION);
        return r.size() > 0 ? r : ProgramIndex.ROTATION;
    }

    function nameOf(id as String) as String {
        var all = ids();
        var ns = names();
        for (var i = 0; i < all.size() && i < ns.size(); i++) {
            if (all[i].equals(id)) {
                return ns[i];
            }
        }
        return id;
    }

    function knows(id as String) as Boolean {
        var all = ids();
        for (var i = 0; i < all.size(); i++) {
            if (all[i].equals(id)) {
                return true;
            }
        }
        return false;
    }

    // The compiled session: from the installed plan, else (or if a piece is missing) the built-in one.
    function load(id as String) as Dictionary {
        var s = loadStored(id);
        if (s != null) {
            return s;
        }
        return Application.loadResource(ProgramIndex.res(id) as ResourceId) as Dictionary;
    }

    function loadStored(id as String) as Dictionary? {
        var ver = version();
        if (ver == null) {
            return null;
        }
        var p = prefix(ver, id);
        var meta = Application.Storage.getValue(p + "m");
        if (!(meta instanceof Array) || (meta as Array).size() != 3) {
            return null;
        }
        var m = meta as Array;
        var steps = [] as Array<Dictionary>;
        for (var i = 0; i < (m[1] as Number); i++) {
            var c = Application.Storage.getValue(p + "s" + i);
            if (!(c instanceof Array)) {
                return null;
            }
            steps.addAll(c as Array<Dictionary>);
        }
        var ex = {} as Dictionary;
        for (var i = 0; i < (m[2] as Number); i++) {
            var c = Application.Storage.getValue(p + "e" + i);
            if (!(c instanceof Dictionary)) {
                return null;
            }
            var keys = (c as Dictionary).keys();
            for (var j = 0; j < keys.size(); j++) {
                ex[keys[j]] = (c as Dictionary)[keys[j]];
            }
        }
        return {"id" => id, "name" => m[0], "steps" => steps, "ex" => ex};
    }

    function prefix(ver as Number, id as String) as String {
        return "ps." + ver.toString() + "." + id + ".";
    }

    // ---- installing a downloaded plan -------------------------------------------------------

    // Remember what is being staged so that an interrupted download cannot leak storage for ever.
    function beginStage(ver as Number, idList as Array<String>) as Void {
        discardStage();
        Application.Storage.setValue("pg", {"v" => ver, "i" => idList});
    }

    function discardStage() as Void {
        var g = Application.Storage.getValue("pg");
        if (g instanceof Dictionary) {
            var gv = (g as Dictionary)["v"];
            var gi = (g as Dictionary)["i"];
            // staging the version already installed means rewriting the live plan's chunks: leave them
            if (gv instanceof Number && gi instanceof Array && gv != version()) {
                for (var i = 0; i < (gi as Array).size(); i++) {
                    drop(gv as Number, (gi as Array)[i] as String);
                }
            }
        }
        Application.Storage.deleteValue("pg");
    }

    // Writes one session of a plan (as served by GET /v1/plan/sessions/:id). false = not stored
    // (malformed, too big or storage full); nothing of it is left behind.
    function stage(ver as Number, id as String, s as Dictionary) as Boolean {
        var steps = s["steps"];
        var ex = s["ex"];
        var name = s["name"];
        if (!(steps instanceof Array) || !(ex instanceof Dictionary) || !(name instanceof String)) {
            return false;
        }
        var all = steps as Array;
        var keys = (ex as Dictionary).keys();
        var stepChunks = (all.size() + STEP_CHUNK - 1) / STEP_CHUNK;
        var exChunks = (keys.size() + EX_CHUNK - 1) / EX_CHUNK;
        if (all.size() == 0 || stepChunks > MAX_CHUNKS || exChunks > MAX_CHUNKS) {
            return false;
        }
        var p = prefix(ver, id);
        try {
            for (var n = 0; n < stepChunks; n++) {
                Application.Storage.setValue(p + "s" + n, all.slice(n * STEP_CHUNK, (n + 1) * STEP_CHUNK));
            }
            for (var n = 0; n < exChunks; n++) {
                var part = {} as Dictionary;
                for (var j = n * EX_CHUNK; j < (n + 1) * EX_CHUNK && j < keys.size(); j++) {
                    part[keys[j]] = (ex as Dictionary)[keys[j]];
                }
                Application.Storage.setValue(p + "e" + n, part);
            }
            Application.Storage.setValue(p + "m", [name, stepChunks, exChunks]);
        } catch (e) {
            drop(ver, id);
            return false;
        }
        return true;
    }

    // All sessions staged: switch to the new plan in one write, then free the old plan's chunks.
    function commit(ver as Number, idList as Array<String>, nameList as Array<String>, rot as Array<String>) as Void {
        var oldVer = version();
        var oldIds = ids();
        Loads.snapshot();   // while the old plan still names its exercises, so that their loads stay in later copies
        Application.Storage.setValue("plan", {"v" => ver, "i" => idList, "n" => nameList, "r" => rot});
        Application.Storage.deleteValue("pg");
        if (oldVer != null && oldVer != ver) {
            for (var i = 0; i < oldIds.size(); i++) {
                drop(oldVer, oldIds[i]);
            }
        }
    }

    function drop(ver as Number, id as String) as Void {
        var p = prefix(ver, id);
        for (var n = 0; n < MAX_CHUNKS; n++) {
            Application.Storage.deleteValue(p + "s" + n);
            Application.Storage.deleteValue(p + "e" + n);
        }
        Application.Storage.deleteValue(p + "m");
    }
}
