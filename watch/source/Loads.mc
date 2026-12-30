import Toybox.Application;
import Toybox.Lang;

// The working loads as one copy, the shape GET and POST /v1/loads carry:
//   {"rot": rotation pointer, "x": {<exercise key>: {w, l, lw, h, p}}}
// The watch sends it after each sync and takes it back when its storage was found empty.
//
// Storage keys of this module:
//   ls  "pending" = the app started empty and has not taken its loads back yet; "ok" otherwise
//   lr  a rotation session was saved while pending: the watch's own rotation pointer is the newer one
//   rk  exercise keys that have been in a copy, sent or taken back: a plan or a build that drops an exercise
//       leaves its loads in storage, and later copies must still carry them
module Loads {
    // At app start, once per install: an empty storage is either a new install or a wiped one.
    function detect() as Void {
        if (Application.Storage.getValue("ls") == null) {
            Application.Storage.setValue("ls", isEmpty() ? "pending" : "ok");
        }
    }

    function pending() as Boolean {
        return "pending".equals(Application.Storage.getValue("ls"));
    }

    function isEmpty() as Boolean {
        return Store.historyCount() == 0 && isBlank(snapshot());
    }

    // Nothing to tell the server.
    function isBlank(copy as Dictionary) as Boolean {
        return !copy.hasKey("rot") && (copy["x"] as Dictionary).size() == 0;
    }

    // Every exercise that may hold a value: the installed and the built-in programs', and those in rk.
    function keys() as Array<String> {
        var seen = {} as Dictionary;
        var ids = Program.ids();
        for (var i = 0; i < ids.size(); i++) {
            var stored = Program.loadStored(ids[i]);
            if (stored != null) {
                addAll(seen, (stored["ex"] as Dictionary).keys());
            }
        }
        for (var i = 0; i < ProgramIndex.IDS.size(); i++) {
            var s = Application.loadResource(ProgramIndex.res(ProgramIndex.IDS[i]) as ResourceId) as Dictionary;
            addAll(seen, (s["ex"] as Dictionary).keys());
        }
        var restored = Application.Storage.getValue("rk");
        if (restored instanceof Array) {
            addAll(seen, restored as Array);
        }
        return seen.keys() as Array<String>;
    }

    function addAll(to as Dictionary, list as Array) as Void {
        for (var i = 0; i < list.size(); i++) {
            to[list[i] as String] = true;
        }
    }

    function remember(list as Array) as Void {
        var all = {} as Dictionary;
        var known = Application.Storage.getValue("rk");
        if (known instanceof Array) {
            addAll(all, known as Array);
        }
        addAll(all, list);
        if (all.size() > 0) {
            Application.Storage.setValue("rk", all.keys() as Array<Application.PropertyValueType>);
        }
    }

    function snapshot() as Dictionary {
        var x = {} as Dictionary;
        var all = keys();
        for (var i = 0; i < all.size(); i++) {
            var values = Store.valuesOf(all[i]);
            if (values.size() > 0) {
                x[all[i]] = values;
            }
        }
        remember(x.keys());
        var copy = {"x" => x} as Dictionary;
        var rot = Store.rotationPointer();
        if (rot != null) {
            copy["rot"] = rot;
        }
        return copy;
    }

    // True when an answer of GET /v1/loads can be read as a copy.
    function readable(data as Dictionary) as Boolean {
        var x = data["x"];
        if (!(x instanceof Dictionary) || !(data["rot"] == null || data["rot"] instanceof Number)) {
            return false;
        }
        var keys = (x as Dictionary).keys();
        for (var i = 0; i < keys.size(); i++) {
            var e = (x as Dictionary)[keys[i]];
            if (!(keys[i] instanceof String) || !(e instanceof Dictionary) || !readableValues(e as Dictionary)) {
                return false;
            }
        }
        return true;
    }

    function readableValues(e as Dictionary) as Boolean {
        var w = e["w"];
        var lw = e["lw"];
        var l = e["l"];
        if ((w != null && !isNumeric(w)) || (lw != null && !isNumeric(lw)) || (e["h"] != null && !(e["h"] instanceof String))
                || (e["p"] != null && !(e["p"] instanceof Boolean)) || (l != null && !(l instanceof Array))) {
            return false;
        }
        for (var i = 0; l != null && i < (l as Array).size(); i++) {
            if (!((l as Array)[i] instanceof Number)) {
                return false;
            }
        }
        return true;
    }

    // Writes a copy into storage and ends the pending state. The state is written last: a restore cut short
    // is done again at the next sync.
    function restore(copy as Dictionary) as Void {
        var x = copy["x"] as Dictionary;
        var keys = x.keys();
        for (var i = 0; i < keys.size(); i++) {
            Store.putValues(keys[i] as String, x[keys[i]] as Dictionary);
        }
        remember(keys);
        if (copy["rot"] != null && Application.Storage.getValue("lr") != true) {
            Store.setRotationPointer(copy["rot"] as Number);
        }
        Application.Storage.deleteValue("lr");
        Store.markLastWeightsFilled();
        Application.Storage.setValue("ls", "ok");
    }

    // [values that are the same in both copies, values either copy holds]. The rotation pointer is one value.
    function compare(sent as Dictionary, read as Dictionary) as Array<Number> {
        var tally = [0, 0] as Array<Number>;
        count(sent["rot"], read["rot"], tally);
        var a = sent["x"] as Dictionary;
        var b = read["x"] as Dictionary;
        var all = {} as Dictionary;
        addAll(all, a.keys());
        addAll(all, b.keys());
        var keys = all.keys();
        var fields = ["w", "l", "lw", "h", "p"];
        for (var i = 0; i < keys.size(); i++) {
            for (var j = 0; j < fields.size(); j++) {
                var va = a.hasKey(keys[i]) ? (a[keys[i]] as Dictionary)[fields[j]] : null;
                var vb = b.hasKey(keys[i]) ? (b[keys[i]] as Dictionary)[fields[j]] : null;
                count(va, vb, tally);
            }
        }
        return tally;
    }

    function count(a as Object?, b as Object?, tally as Array<Number>) as Void {
        if (a == null && b == null) {
            return;
        }
        tally[1] += 1;
        if (same(a, b)) {
            tally[0] += 1;
        }
    }

    function isNumeric(v as Object?) as Boolean {
        return v instanceof Number || v instanceof Float || v instanceof Double || v instanceof Long;
    }

    // The server's JSON may give back 30 for a stored 30.0.
    function same(a as Object?, b as Object?) as Boolean {
        if (a == null || b == null) {
            return false;
        }
        if (isNumeric(a)) {
            return isNumeric(b) && ((a as Numeric).toDouble() - (b as Numeric).toDouble()).abs() < 0.001;
        }
        if (a instanceof Array) {
            if (!(b instanceof Array) || (b as Array).size() != (a as Array).size()) {
                return false;
            }
            for (var i = 0; i < (a as Array).size(); i++) {
                if (!same((a as Array)[i], (b as Array)[i])) {
                    return false;
                }
            }
            return true;
        }
        return a.equals(b);
    }
}
