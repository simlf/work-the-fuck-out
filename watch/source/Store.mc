import Toybox.Application;
import Toybox.Lang;

// Persistent state on the watch: working weights, last reps, hints, rotation, history.
module Store {
    function getWeight(key as String, dflt as Float) as Float {
        var v = Application.Storage.getValue("w." + key);
        return v == null ? dflt : (v as Numeric).toFloat();
    }

    function setWeight(key as String, w as Float) as Void {
        Application.Storage.setValue("w." + key, w);
    }

    function getLast(key as String) as Array<Number>? {
        return Application.Storage.getValue("l." + key) as Array<Number>?;
    }

    function setLast(key as String, reps as Array<Number>) as Void {
        Application.Storage.setValue("l." + key, reps);
    }

    // Weight of the last set logged for the exercise in the session its last reps come from.
    function getLastWeight(key as String) as Float? {
        var v = Application.Storage.getValue("lw." + key);
        return v == null ? null : (v as Numeric).toFloat();
    }

    function setLastWeight(key as String, w as Float) as Void {
        Application.Storage.setValue("lw." + key, w);
    }

    // Sessions saved before last weights were stored have them in the history only: true once they were taken from it.
    function lastWeightsFilled() as Boolean {
        return Application.Storage.getValue("lwf") == true;
    }

    function markLastWeightsFilled() as Void {
        Application.Storage.setValue("lwf", true);
    }

    function getHint(key as String) as String? {
        return Application.Storage.getValue("h." + key) as String?;
    }

    // progressed = load was raised after the last session: restart at the bottom of the range.
    function isProgressed(key as String) as Boolean {
        return Application.Storage.getValue("p." + key) == true;
    }

    function setOutcome(key as String, hint as String?, progressed as Boolean) as Void {
        if (hint == null) {
            Application.Storage.deleteValue("h." + key);
        } else {
            Application.Storage.setValue("h." + key, hint);
        }
        Application.Storage.setValue("p." + key, progressed);
    }

    // The last refused try of an exercise, kept on the watch only (see Progress): {"s" => start of the session
    // it was refused in, "w" => the working weight then, "c" => refusals in a row, 1 or 2}.
    function getRefusal(key as String) as Dictionary? {
        var v = Application.Storage.getValue("t." + key);
        return v instanceof Dictionary ? v as Dictionary : null;
    }

    function setRefusal(key as String, refusal as Dictionary) as Void {
        Application.Storage.setValue("t." + key, refusal as Dictionary<Application.PropertyKeyType, Application.PropertyValueType>);
    }

    function clearRefusal(key as String) as Void {
        Application.Storage.deleteValue("t." + key);
    }

    // What the server's copy holds of one exercise (see Loads), keys absent when nothing is stored.
    function valuesOf(key as String) as Dictionary {
        var out = {} as Dictionary;
        var prefixes = ["w.", "l.", "lw.", "h.", "p."];
        for (var i = 0; i < prefixes.size(); i++) {
            var v = Application.Storage.getValue(prefixes[i] + key);
            if (v != null) {
                out[prefixes[i].substring(0, prefixes[i].length() - 1)] = v;
            }
        }
        return out;
    }

    // Makes the exercise hold exactly these values.
    function putValues(key as String, values as Dictionary) as Void {
        var names = ["w", "l", "lw", "h", "p"];
        for (var i = 0; i < names.size(); i++) {
            var v = values[names[i]];
            var at = names[i] + "." + key;
            if (v == null) {
                Application.Storage.deleteValue(at);
            } else if (names[i].equals("w") || names[i].equals("lw")) {
                Application.Storage.setValue(at, (v as Numeric).toFloat());
            } else {
                Application.Storage.setValue(at, v as Application.PropertyValueType);
            }
        }
    }

    function rotationPointer() as Number? {
        return Application.Storage.getValue("rot") as Number?;
    }

    function setRotationPointer(n as Number) as Void {
        Application.Storage.setValue("rot", n);
    }

    function nextSession() as String {
        var i = Application.Storage.getValue("rot");
        var n = i == null ? 0 : i as Number;
        var rot = Program.rotation();
        return rot[n % rot.size()];
    }

    // Doing a rotation session moves the pointer to the one after it; bonus sessions don't.
    function advanceRotation(id as String) as Void {
        var rot = Program.rotation();
        for (var i = 0; i < rot.size(); i++) {
            if (rot[i].equals(id)) {
                Application.Storage.setValue("rot", (i + 1) % rot.size());
                return;
            }
        }
    }

    function historyCount() as Number {
        var n = Application.Storage.getValue("hn");
        return n == null ? 0 : n as Number;
    }

    function getHistory(n as Number) as Dictionary? {
        var r = Application.Storage.getValue("hist." + n);
        return r instanceof Dictionary ? r as Dictionary : null;
    }

    // History records not yet confirmed by the server, oldest first. Records saved before the
    // watch could sync have no queue yet: all of them are still to send (the server ignores repeats).
    function pending() as Array<Number> {
        var q = Application.Storage.getValue("hq");
        if (q instanceof Array) {
            return q as Array<Number>;
        }
        var all = [] as Array<Number>;
        for (var i = 0; i < historyCount(); i++) {
            all.add(i);
        }
        return all;
    }

    // Uploaded (or refused for good by the server): the record stays in the local history either way.
    function markDone(n as Number) as Void {
        var left = [] as Array<Number>;
        var q = pending();
        for (var i = 0; i < q.size(); i++) {
            if (q[i] != n) {
                left.add(q[i]);
            }
        }
        Application.Storage.setValue("hq", left);
    }

    function appendHistory(rec as Dictionary) as Void {
        var n = historyCount();
        var q = pending();
        q.add(n);
        Application.Storage.setValue("hist." + n, rec);
        Application.Storage.setValue("hq", q);
        Application.Storage.setValue("hn", n + 1);
    }
}
