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
                :name => "Muscu " + id,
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

    function peek() as Dictionary? {
        var i = idx + 1;
        while (i < steps.size() && steps[i].hasKey("sk")) {
            i += 1;
        }
        return i < steps.size() ? steps[i] : null;
    }

    // Working sets after step `i`: what the session still holds once that step is done. Counted from the
    // steps, so a skipped step or block drops out of it.
    function setsAfter(i as Number) as Number {
        var n = 0;
        for (var k = i + 1; k < steps.size(); k++) {
            if ((steps[k]["t"] as String).equals("s")) {
                n += 1;
            }
        }
        return n;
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

    function defaultReps(st as Dictionary) as Number {
        var key = st["x"] as String;
        var e = exOf(st);
        if (Store.isProgressed(key)) {
            return e["lo"] as Number;
        }
        var last = Store.getLast(key);
        var rd = st["rd"] as Number;
        if (last != null && last.size() >= rd) {
            return last[rd - 1];
        }
        return e["hi"] as Number;
    }

    // value = reps, or seconds held for a timed exercise.
    function logSet(value as Number) as Void {
        var st = step();
        var key = st["x"] as String;
        var rec = {"k" => key, "r" => value, "rd" => st["rd"]};
        var w = weightOf(key);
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
        var at = key.find("~");
        return at == null ? key : key.substring(0, at) as String;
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

    // Double progression: every planned set at the top of the range -> add the smallest load.
    function applyProgression() as Void {
        var byKey = {};
        var lastW = {};
        for (var i = 0; i < logged.size(); i++) {
            var k = logged[i]["k"] as String;
            if (!byKey.hasKey(k)) {
                byKey[k] = [] as Array<Number>;
            }
            (byKey[k] as Array<Number>).add(logged[i]["r"] as Number);
            if (logged[i]["w"] != null) {
                lastW[k] = logged[i]["w"];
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
            Store.setLast(k, reps);
            if (lastW.hasKey(k)) {
                Store.setLastWeight(k, (lastW[k] as Numeric).toFloat());
            }
            if (!e.hasKey("hi")) {
                continue;
            }
            var hi = e["hi"] as Number;
            var top = reps.size() >= (e["sets"] as Number);
            for (var j = 0; j < reps.size(); j++) {
                if (reps[j] < hi) {
                    top = false;
                }
            }
            var inc = incOf(k);
            var w = weightOf(k);
            if (top && inc > 0 && w != null) {
                Store.setWeight(k, w + inc);
                Store.setOutcome(k, "+" + Fmt.kg(inc) + " kg, repars a " + e["lo"] + " reps", true);
            } else if (top) {
                Store.setOutcome(k, "Top atteint : rends-le plus dur", false);
            } else {
                Store.setOutcome(k, null, false);
            }
        }
    }
}
