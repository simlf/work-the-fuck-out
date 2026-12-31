import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// One running session: the flattened step list, the logged sets and the FIT recording.
class Workout {
    var id as String;
    var name as String;
    var steps as Array<Dictionary>;
    var ex as Dictionary;
    var idx as Number = 0;
    var logged as Array<Dictionary> = [] as Array<Dictionary>;
    var weights as Dictionary = {};
    var startMs as Number;
    var startEpoch as Number;
    var planVersion as Number? = null;
    var loadsPending as Boolean = false;   // started before the app had its loads back
    var counted as Boolean;                // a session of the rotation: a bonus one gets no target and no try
    var states as Dictionary = {};         // by exercise, see Progress
    var startWeights as Dictionary = {};   // the weights those states were judged at
    var decided as Dictionary = {};        // block -> {"x" => key, "d" => :refused, :taken or :own}
    var session as ActivityRecording.Session? = null;

    function initialize(sessionId as String) {
        id = sessionId;
        var stored = Program.loadStored(sessionId);
        var data = stored != null ? stored : Program.load(sessionId);
        name = data["name"] as String;
        steps = data["steps"] as Array<Dictionary>;
        ex = data["ex"] as Dictionary;
        fillLastWeights();
        var keys = ex.keys();
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i] as String;
            var e = ex[k] as Dictionary;
            inheritFromPlanned(k, e);
            if (e.hasKey("inc")) {
                weights[k] = Store.getWeight(k, e.hasKey("w0") ? (e["w0"] as Numeric).toFloat() : 0.0);
            }
        }
        startMs = System.getTimer();
        startEpoch = Time.now().value();
        counted = Program.rotation().indexOf(id) >= 0;
        var weighted = weights.keys();
        for (var i = 0; i < weighted.size(); i++) {
            startWeights[weighted[i]] = weights[weighted[i]];
        }
        states = Progress.scan(ex, startWeights);
        planVersion = stored != null ? Program.version() : null;
        loadsPending = Loads.pending();
    }

    // An alternative's entry only lists what differs from the exercise it replaces.
    function inheritFromPlanned(key as String, e as Dictionary) as Void {
        var origin = originOf(key);
        if (origin.equals(key)) {
            return;
        }
        var o = ex[origin] as Dictionary;
        e["sets"] = o["sets"];
        if (o.hasKey("rir")) {
            e["rir"] = o["rir"];
        }
        if (!e.hasKey("lo") && !e.hasKey("hold")) {
            var names = ["lo", "hi", "hold"];
            for (var i = 0; i < names.size(); i++) {
                if (o.hasKey(names[i])) {
                    e[names[i]] = o[names[i]];
                }
            }
        }
    }

    function startRecording() as Void {
        if (Toybox has :ActivityRecording) {
            var s = ActivityRecording.createSession({
                :name => ProgramIndex.ACTIVITY_NAME + " " + id,
                :sport => Activity.SPORT_TRAINING,
                :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING
            });
            s.start();
            session = s;
        }
    }

    function step() as Dictionary {
        return steps[idx];
    }

    // True when every working set after step `i` belongs to its block: that block ends the session.
    function inLastBlock(i as Number) as Boolean {
        var b = steps[i]["b"] as String;
        for (var k = i + 1; k < steps.size(); k++) {
            if ((steps[k]["t"] as String).equals("s") && !(steps[k]["b"] as String).equals(b)) {
                return false;
            }
        }
        return true;
    }

    function exOf(st as Dictionary) as Dictionary {
        return ex[st["x"]] as Dictionary;
    }

    function weightOf(key as String) as Float? {
        return weights[key] as Float?;
    }

    function incOf(key as String) as Float {
        var e = ex[key] as Dictionary;
        return e.hasKey("inc") ? (e["inc"] as Numeric).toFloat() : 0.0;
    }

    function isAdded(key as String) as Boolean {
        return (ex[key] as Dictionary).hasKey("add");
    }

    // Persisted right away: a weight found during calibration survives a discarded session.
    function setWeight(key as String, w as Float) as Void {
        // Choosing a weight on the set that offers a try answers it, for the whole superset: the working weight,
        // which the picker opens on, refuses it.
        if (idx < steps.size()) {
            var st = step();
            if (tryWeight(st) != null && key.equals(st["x"])) {
                decide(st, Progress.sameWeight(w, weightOf(key)) ? :refused : :own);
            }
        }
        weights[key] = w;
        Store.setWeight(key, w);
    }

    // Dumbbell lifts log ONE dumbbell (per hand): "/main" on every label.
    function isPerHand(key as String) as Boolean {
        return (ex[key] as Dictionary).hasKey("ph");
    }

    function weightLabel(key as String, w as Float) as String {
        if (isPerHand(key) && w > 0) {
            return Fmt.kg(w) + " kg/main";
        }
        if (isAdded(key)) {
            return w > 0 ? "+" + Fmt.kg(w) + " kg" : "Lest 0";
        }
        return Fmt.kg(w) + " kg";
    }

    // The weight logged last time (see Store.getLastWeight), or null when there is none to show:
    // a 0 is a weight only as added load ("Lest 0"); on a plain lift it means the weight was never set.
    function lastWeightOf(key as String) as Float? {
        var v = Store.getLastWeight(key);
        return v != null && (v > 0.0 || isAdded(key)) ? v : null;
    }

    // Once per watch: last weights of the sessions saved before they were stored, read from the history,
    // oldest first so the newest wins, by the rule applyProgression follows.
    function fillLastWeights() as Void {
        if (Store.lastWeightsFilled()) {
            return;
        }
        var last = {};
        for (var n = 0; n < Store.historyCount(); n++) {
            var rec = Store.getHistory(n);
            if (rec == null || !(rec["sets"] instanceof Array)) {
                continue;
            }
            var sets = rec["sets"] as Array<Dictionary>;
            var replaced = {};
            for (var i = 0; i < sets.size(); i++) {
                var k = sets[i]["k"] as String;
                if (!originOf(k).equals(k)) {
                    replaced[originOf(k)] = true;
                }
            }
            for (var i = 0; i < sets.size(); i++) {
                var k = sets[i]["k"] as String;
                if (!replaced.hasKey(k) && sets[i]["w"] != null) {
                    last[k] = sets[i]["w"];
                }
            }
        }
        var keys = last.keys();
        for (var i = 0; i < keys.size(); i++) {
            Store.setLastWeight(keys[i] as String, (last[keys[i]] as Numeric).toFloat());
        }
        Store.markLastWeightsFilled();
    }

    // The exercise of a block that is offered a try: its first one, in the program's order, to have earned it,
    // unless the block's try has been answered. A superset gets one try at most.
    function tryKeyOf(block as String) as String? {
        if (!counted || decided.hasKey(block)) {
            return null;
        }
        var now = Time.now().value();
        for (var i = 0; i < steps.size(); i++) {
            var st = steps[i];
            if ((st["t"] as String).equals("s") && (st["b"] as String).equals(block) && st["rd"] == 1) {
                var key = st["x"] as String;
                if (Progress.sameWeight(weightOf(key), startWeights[key])
                        && Progress.mayTry(ex[key] as Dictionary, weightOf(key), states[key] as Dictionary?, now)) {
                    return key;
                }
            }
        }
        return null;
    }

    // The load step `st` offers to try, one step up, or null. Only a first working set offers one.
    function tryWeight(st as Dictionary) as Float? {
        if (!(st["t"] as String).equals("s") || st["rd"] != 1) {
            return null;
        }
        var key = st["x"] as String;
        var offered = tryKeyOf(st["b"] as String);
        return offered != null && offered.equals(key) ? (weightOf(key) as Float) + incOf(key) : null;
    }

    function decide(st as Dictionary, d as Symbol) as Void {
        decided[st["b"]] = {"x" => st["x"], "d" => d};
    }

    // Whether the try of exercise `key` has been made in this session.
    function tried(key as String) as Boolean {
        var all = decided.values();
        for (var i = 0; i < all.size(); i++) {
            var d = all[i] as Dictionary;
            if (d["d"] == :taken && key.equals(d["x"])) {
                return true;
            }
        }
        return false;
    }

    // Reps the watch hopes for on working set `st`: one more than the same set did last time at this weight.
    function aim(st as Dictionary) as Number? {
        var e = exOf(st);
        var key = st["x"] as String;
        if (!counted || !e.hasKey("hi") || Progress.isStale(states[key] as Dictionary?, Time.now().value())) {
            return null;
        }
        var last = lastReps(st);
        return last != null && last < (e["hi"] as Number) ? last + 1 : null;
    }

    // Reps the same set did last time at the weight on the bar, or null when none are known there.
    function lastReps(st as Dictionary) as Number? {
        var key = st["x"] as String;
        var rd = st["rd"] as Number;
        if (tryWeight(st) != null) {
            return null;
        }
        var state = states[key] as Dictionary?;
        if (state != null && state.hasKey("r")) {
            var done = (state["r"] as Dictionary)[rd] as Array?;
            return done != null && Progress.sameWeight(done[1], weightOf(key)) ? done[0] as Number : null;
        }
        // No history of it, such as after a reinstall: the stored reps, which have the last set's weight only.
        var last = Store.getLast(key);
        if (last == null || last.size() < rd || !Progress.sameWeight(Store.getLastWeight(key), weightOf(key))) {
            return null;
        }
        return last[rd - 1];
    }

    // value = reps, or seconds held for a timed exercise.
    function logSet(value as Number) as Void {
        var st = step();
        var key = st["x"] as String;
        var rec = {"k" => key, "r" => value, "rd" => st["rd"]};
        var w = weightOf(key);
        var offered = tryWeight(st);
        if (offered != null) {
            w = offered;
            decide(st, :taken);
        }
        if (w != null) {
            rec["w"] = w;
        }
        logged.add(rec);
        var s = session;
        if (s != null) {
            s.addLap();
        }
    }

    // Ramp-up steps of a swapped-in bodyweight exercise are marked "sk" and never shown.
    function advance() as Boolean {
        idx += 1;
        while (idx < steps.size() && steps[idx].hasKey("sk")) {
            idx += 1;
        }
        return idx < steps.size();
    }

    // The planned exercise a key stands for: itself, or the one an alternative replaces
    // (an alternative's key is "<planned key>~<slug>").
    function originOf(key as String) as String {
        return Progress.originOf(key);
    }

    // Keys the exercise can be swapped for, in menu order: the planned exercise first when an
    // alternative is current, then the alternatives ("i" = order). Never the current one.
    function alternativesOf(key as String) as Array<String> {
        var origin = originOf(key);
        var out = [] as Array<String>;
        if (!origin.equals(key)) {
            out.add(origin);
        }
        var found = [] as Array<String>;
        var order = [] as Array<Number>;
        var keys = ex.keys();
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i] as String;
            var e = ex[k] as Dictionary;
            if (!k.equals(key) && !originOf(k).equals(k) && originOf(k).equals(origin)) {
                var pos = 0;
                while (pos < order.size() && order[pos] < (e["i"] as Number)) {
                    pos += 1;
                }
                found.add(k);
                order.add(e["i"] as Number);
                for (var j = found.size() - 1; j > pos; j--) {   // shift to open the slot
                    found[j] = found[j - 1];
                    order[j] = order[j - 1];
                }
                found[pos] = k;
                order[pos] = e["i"] as Number;
            }
        }
        for (var i = 0; i < found.size(); i++) {
            out.add(found[i]);
        }
        return out;
    }

    // Swap an exercise for another one for the rest of its block (a machine is taken).
    // Steps already done keep their key; the new key logs and progresses on its own,
    // so a planned exercise that lost any set keeps its weight, last reps and hint
    // (see applyProgression). `start` is the first step to rewrite: the current one, or the
    // intro of the next block when the swap is made during the rest before it.
    function swapExercise(from as String, to as String, start as Number) as Void {
        var block = steps[start]["b"] as String;
        var withLoad = (ex[to] as Dictionary).hasKey("inc");
        for (var i = start; i < steps.size() && (steps[i]["b"] as String).equals(block); i++) {
            var st = steps[i];
            if (st.hasKey("x") && (st["x"] as String).equals(from)) {
                st["x"] = to;
                if ((st["t"] as String).equals("r")) {
                    if (withLoad) {
                        st.remove("sk");
                    } else {
                        st["sk"] = 1;
                    }
                }
            }
            if (st.hasKey("xs")) {
                var xs = st["xs"] as Array<String>;
                for (var j = 0; j < xs.size(); j++) {
                    if (xs[j].equals(from)) {
                        xs[j] = to;
                    }
                }
            }
        }
    }

    function skipBlock() as Boolean {
        var b = step()["b"] as String;
        while (idx < steps.size() && (steps[idx]["b"] as String).equals(b)) {
            idx += 1;
        }
        return idx < steps.size();
    }

    function elapsedS() as Number {
        return (System.getTimer() - startMs) / 1000;
    }

    function finish(save as Boolean) as Void {
        var s = session;
        if (s != null) {
            if (s.isRecording()) {
                s.stop();
            }
            if (save) {
                s.save();
            } else {
                s.discard();
            }
            session = null;
        }
        if (!save) {
            return;
        }
        applyProgression();
        var rec = {"id" => id, "start" => startEpoch, "dur" => elapsedS(), "sets" => logged};
        if (planVersion != null) {
            rec["plan_version"] = planVersion;
        }
        if (loadsPending) {
            rec["loads_pending"] = true;
        }
        Store.appendHistory(rec);
        Store.advanceRotation(id);
        if (loadsPending && Program.rotation().indexOf(id) >= 0) {
            Application.Storage.setValue("lr", true);
        }
        syncAfterSave();
    }

    // Double progression: every planned set at the top of the range -> add the smallest load. A held try
    // (its set at the bottom of the range or more) earns that same raise.
    function applyProgression() as Void {
        saveAnswers();
        var byKey = {};
        var lastW = {};
        var atWorking = {};   // key -> false once a set was done at another weight than the working one
        var offTry = {};      // key -> true once a later set left the weight a try is offered from
        for (var i = 0; i < logged.size(); i++) {
            var k = logged[i]["k"] as String;
            if (!byKey.hasKey(k)) {
                byKey[k] = [] as Array<Number>;
                atWorking[k] = true;
            }
            (byKey[k] as Array<Number>).add(logged[i]["r"] as Number);
            if (logged[i]["w"] != null) {
                lastW[k] = logged[i]["w"];
            }
            if (!Progress.sameWeight(logged[i]["w"], weightOf(k))) {
                atWorking[k] = false;
            }
            if (logged[i]["rd"] != 1 && !Progress.sameWeight(logged[i]["w"], startWeights[k])) {
                offTry[k] = true;
            }
        }
        var keys = byKey.keys();
        var replaced = {};
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i] as String;
            if (!originOf(k).equals(k)) {
                replaced[originOf(k)] = true;
            }
        }
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i] as String;
            var reps = byKey[k] as Array<Number>;
            if (replaced.hasKey(k)) {
                continue;   // some sets went to an alternative: weight, reps and hint stay as they were
            }
            var e = ex[k] as Dictionary;
            var made = tried(k);
            var failed = made && reps[0] < (e["lo"] as Number);
            // A failed try keeps what the first set did at the working weight; alone, it changes nothing.
            var before = Store.getLast(k);
            if (!failed || reps.size() > 1) {
                if (failed && before != null && !offTry.hasKey(k)) {
                    var kept = reps.slice(0, null);
                    kept[0] = before[0];
                    Store.setLast(k, kept);
                } else {
                    Store.setLast(k, reps);
                }
                if (lastW.hasKey(k)) {
                    Store.setLastWeight(k, (lastW[k] as Numeric).toFloat());
                }
            }
            if (!e.hasKey("hi")) {
                continue;
            }
            var hi = e["hi"] as Number;
            var top = reps.size() >= (e["sets"] as Number) && (!made || atWorking[k] as Boolean);
            for (var j = 0; j < reps.size(); j++) {
                if (reps[j] < hi) {
                    top = false;
                }
            }
            // A weight chosen after the try stands: the raise starts from the weight the try was offered at.
            var held = made && !failed && Progress.sameWeight(weightOf(k), startWeights[k]);
            var inc = incOf(k);
            var w = weightOf(k);
            if ((top || held) && inc > 0 && w != null) {
                Store.setWeight(k, w + inc);
                Store.setOutcome(k, "+" + Fmt.kg(inc) + " kg, repars a " + e["lo"] + " reps", true);
            } else if (top) {
                Store.setOutcome(k, "Top atteint : rends-le plus dur", false);
            } else {
                Store.setOutcome(k, null, false);
            }
        }
    }

    // Refusals in a row, per exercise: a try made ends them.
    function saveAnswers() as Void {
        var all = decided.values();
        for (var i = 0; i < all.size(); i++) {
            var d = all[i] as Dictionary;
            var key = d["x"] as String;
            if (d["d"] == :refused) {
                var state = states[key] as Dictionary;
                var again = state.hasKey("c") && state["c"] == 1;
                Store.setRefusal(key, {"s" => startEpoch, "w" => startWeights[key], "c" => again ? 2 : 1});
            } else {
                Store.clearRefusal(key);
            }
        }
    }
}
