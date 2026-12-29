import Toybox.Application;
import Toybox.Lang;

// Today's planned items, as served by GET /v1/today?date=<local date>, kept in a compact form
// (a run with interval steps can be big) and shown on the home screen in French.
//
// Stored value "td": {"d": "YYYY-MM-DD", "v": plan version, "u": the day's updated_at, "i": [item, ...]} with item
//   strength {"k": "s", "s": session id, "n": session name}
//   run      {"k": "r", "t": type, "d": minutes, "m": metres, "x": cap in metres, "h": [lo, hi] bpm, "z": zone,
//             "o": note}
//   cardio   {"k": "c", "t": modality, "n": name, "d": minutes, "m": metres, "h": [lo, hi] bpm, "z": zone}
// Any absent field is simply not planned. Items of kinds this watch does not know are dropped.
module Today {
    function compact(items as Array) as Array<Dictionary> {
        var out = [] as Array<Dictionary>;
        for (var i = 0; i < items.size() && i < 10; i++) {
            if (!(items[i] instanceof Dictionary)) {
                continue;
            }
            var it = items[i] as Dictionary;
            var kind = it["kind"];
            var c = null;
            if ("strength".equals(kind)) {
                c = {"k" => "s"};
                copy(it, "session", c, "s");
                copy(it, "name", c, "n");
            } else if ("run".equals(kind)) {
                c = {"k" => "r"};
                copy(it, "type", c, "t");
                copyTarget(it, c);
                copy(it, "max_distance_m", c, "x");
                copy(it, "note", c, "o");
            } else if ("cardio".equals(kind)) {
                c = {"k" => "c"};
                copy(it, "modality", c, "t");
                copy(it, "name", c, "n");
                copyTarget(it, c);
            }
            if (c != null) {
                copy(it, "duration_min", c, "d");
                copy(it, "distance_m", c, "m");
                out.add(c);
            }
        }
        return out;
    }

    function copy(from as Dictionary, fromKey as String, to as Dictionary, toKey as String) as Void {
        var v = from[fromKey];
        if (v != null) {
            to[toKey] = v;
        }
    }

    // Heart-rate band and zone only: the pace targets do not fit the small home screen.
    function copyTarget(it as Dictionary, c as Dictionary) as Void {
        var t = it["target"];
        if (!(t instanceof Dictionary)) {
            return;
        }
        copy(t as Dictionary, "hr_bpm", c, "h");
        copy(t as Dictionary, "zone", c, "z");
    }

    function save(date as String, planVersion as Number?, updated, items as Array) as Void {
        Application.Storage.setValue("td", {"d" => date, "v" => planVersion, "u" => updated, "i" => compact(items)});
    }

    // When the server last changed that day's agenda, as it said in the answer kept for `date`.
    function updatedAt(date as String) {
        var td = Application.Storage.getValue("td");
        return td instanceof Dictionary && date.equals((td as Dictionary)["d"]) ? (td as Dictionary)["u"] : null;
    }

    // Today's items, or null when the last answer is for another day (the watch was off for a while)
    // or there never was one.
    function items(date as String) as Array<Dictionary>? {
        var td = Application.Storage.getValue("td");
        if (!(td instanceof Dictionary) || !date.equals((td as Dictionary)["d"])) {
            return null;
        }
        var i = (td as Dictionary)["i"];
        return i instanceof Array ? i as Array<Dictionary> : null;
    }

    // The strength session planned today that this watch has, if any.
    function session(items as Array<Dictionary>?) as String? {
        if (items == null) {
            return null;
        }
        for (var i = 0; i < items.size(); i++) {
            var s = items[i]["s"];
            if ("s".equals(items[i]["k"]) && s instanceof String && Program.knows(s as String)) {
                return s as String;
            }
        }
        return null;
    }

    // The first run planned today: the one the server's workout file describes.
    function run(items as Array<Dictionary>?) as Dictionary? {
        if (items != null) {
            for (var i = 0; i < items.size(); i++) {
                if ("r".equals(items[i]["k"])) {
                    return items[i];
                }
            }
        }
        return null;
    }

    // Runs and other cardio planned today.
    function cardio(items as Array<Dictionary>?) as Array<Dictionary> {
        var out = [] as Array<Dictionary>;
        if (items != null) {
            for (var i = 0; i < items.size(); i++) {
                if (!"s".equals(items[i]["k"])) {
                    out.add(items[i]);
                }
            }
        }
        return out;
    }

    // [title, detail] of a run or cardio item, in French without accents. detail may be "".
    //   Course Z2 45 min   /   FC 130-145  max 7 km
    function describe(it as Dictionary) as Array<String> {
        var run = "r".equals(it["k"]);
        var title = run ? "Course" : cardioName(it);
        if (run && runType(it["t"]).length() > 0) {
            title = title + " " + runType(it["t"]);
        }
        var d = it["d"];
        var m = it["m"];
        if (d instanceof Number) {
            title = title + " " + (d as Number).toString() + " min";
        } else if (m instanceof Number) {
            title = title + " " + Fmt.km(m as Number);
        }
        var parts = [] as Array<String>;
        var h = it["h"];
        if (h instanceof Array && (h as Array).size() == 2) {
            parts.add("FC " + (h as Array)[0].toString() + "-" + (h as Array)[1].toString());
        } else if (it["z"] instanceof Number) {
            parts.add("zone " + (it["z"] as Number).toString());
        }
        var x = it["x"];
        if (x instanceof Number) {
            parts.add("max " + Fmt.km(x as Number));
        }
        return [title, join(parts, "  ")];
    }

    function join(parts as Array<String>, sep as String) as String {
        var s = "";
        for (var i = 0; i < parts.size(); i++) {
            s = i == 0 ? parts[i] : s + sep + parts[i];
        }
        return s;
    }

    function runType(t as Object?) as String {
        var names = {"z2" => "Z2", "easy" => "facile", "tempo" => "tempo", "interval" => "fractionne",
                     "long" => "sortie longue", "recovery" => "recup", "free" => "libre"};
        return t instanceof String && names.hasKey(t) ? names[t] as String : "";
    }

    function cardioName(it as Dictionary) as String {
        var n = it["n"];
        if (n instanceof String && (n as String).length() > 0) {
            return n as String;
        }
        var names = {"swim" => "Natation", "skierg" => "SkiErg", "bike" => "Velo", "indoor-bike" => "Velo salle", "elliptical" => "Elliptique",
                     "stairs" => "Escaliers", "rower" => "Rameur", "yoga" => "Yoga", "mobility" => "Mobilite",
                     "class" => "Cours", "other" => "Cardio"};
        var t = it["t"];
        return t instanceof String && names.hasKey(t) ? names[t] as String : "Cardio";
    }
}
