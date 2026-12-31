import Toybox.Lang;

// The push to progress: what the history already on the watch says of each exercise at today's working weight,
// and whether that earns a try of the next load. Read once when a session starts, so no screen reads storage for it.
//
// A state holds, each key only when known:
//   at  start of the last session that had the exercise
//   r   round -> [reps, weight] of the last session's sets, at whatever weight
//   l   reps of the last session done wholly at today's weight
//   b   best total of the complete sessions at that weight
//   t   total of the last complete session at that weight
//   n   complete sessions since the total last beat the best (or since the count restarted)
//   c   refused tries in a row
module Progress {
    // Newest history records read: about ten weeks of three sessions and a bonus one.
    const HISTORY_DEPTH = 40;
    const STALLED_SESSIONS = 2;
    const STALE_S = 21 * 24 * 3600;
    const BIG_STEP = 0.1;

    function sameWeight(a as Object?, b as Object?) as Boolean {
        if (a == null || b == null) {
            return a == null && b == null;
        }
        return ((a as Numeric).toFloat() - (b as Numeric).toFloat()).abs() < 0.01;
    }

    function originOf(key as String) as String {
        var at = key.find("~");
        return at == null ? key : key.substring(0, at) as String;
    }

    // States of the session's exercises (`ex`), judged at their working weights of today.
    function scan(ex as Dictionary, weights as Dictionary) as Dictionary {
        var out = {} as Dictionary;
        var refusals = {} as Dictionary;
        var all = ex.keys();
        for (var i = 0; i < all.size(); i++) {
            var refused = Store.getRefusal(all[i] as String);
            if (refused != null) {
                refusals[all[i]] = refused;
            }
        }
        var count = Store.historyCount();
        for (var n = count > HISTORY_DEPTH ? count - HISTORY_DEPTH : 0; n < count; n++) {
            var rec = Store.getHistory(n);
            if (rec != null && rec["sets"] instanceof Array && rec["start"] instanceof Number) {
                add(out, ex, weights, refusals, rec["start"] as Number, rec["sets"] as Array<Dictionary>);
            }
        }
        var keys = out.keys();
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i] as String;
            var refusal = refusals[key] as Dictionary?;
            var st = out[key] as Dictionary;
            // A refusal no longer counts once the total has moved or the weight changed.
            if (refusal != null && !st.hasKey("moved") && sameWeight(refusal["w"], weights[key])) {
                st["c"] = refusal["c"];
            }
        }
        return out;
    }

    // One record, oldest first.
    function add(out as Dictionary, ex as Dictionary, weights as Dictionary, refusals as Dictionary, start as Number,
                 sets as Array<Dictionary>) as Void {
        var reps = {} as Dictionary;     // key -> reps of the sets done at today's weight
        var others = {} as Dictionary;   // key -> true when a set was done at another weight
        var replaced = {} as Dictionary;
        var rounds = {} as Dictionary;   // key -> round -> [reps, weight]
        for (var i = 0; i < sets.size(); i++) {
            var key = sets[i]["k"] as String;
            if (!originOf(key).equals(key)) {
                replaced[originOf(key)] = true;
            }
            if (!ex.hasKey(key)) {
                continue;
            }
            if (!reps.hasKey(key)) {
                reps[key] = [] as Array<Number>;
                rounds[key] = {} as Dictionary;
            }
            var byRound = rounds[key] as Dictionary;
            byRound[sets[i]["rd"]] = [sets[i]["r"], sets[i]["w"]];
            if (sameWeight(sets[i]["w"], weights[key])) {
                (reps[key] as Array<Number>).add(sets[i]["r"] as Number);
            } else {
                others[key] = true;
            }
        }
        var keys = reps.keys();
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i] as String;
            var st = out.hasKey(key) ? out[key] as Dictionary : {"n" => 0} as Dictionary;
            out[key] = st;
            st["at"] = start;
            var refusal = refusals[key] as Dictionary?;
            var since = refusal != null && start >= (refusal["s"] as Number);
            // A session that lost sets to another exercise says nothing of progress.
            if (!replaced.hasKey(key)) {
                keepRounds(st, ex[key] as Dictionary, rounds[key] as Dictionary);
                var done = reps[key] as Array<Number>;
                if (others.hasKey(key)) {
                    // The weight changed, or a try was made: the count restarts.
                    st["n"] = 0;
                    st.remove("l");
                    if (done.size() == 0) {
                        st.remove("b");
                        st.remove("t");
                    }
                    if (since) {
                        st["moved"] = true;
                    }
                } else {
                    st["l"] = done;
                    var e = ex[key] as Dictionary;
                    if (done.size() >= (e["sets"] as Number)) {
                        var total = 0;
                        for (var j = 0; j < done.size(); j++) {
                            total += done[j];
                        }
                        st["t"] = total;
                        if (!st.hasKey("b")) {
                            st["b"] = total;
                            st["n"] = 0;
                        } else if (total > (st["b"] as Number)) {
                            st["b"] = total;
                            st["n"] = 0;
                            if (since) {
                                st["moved"] = true;
                            }
                        } else {
                            st["n"] = (st["n"] as Number) + 1;
                        }
                    }
                }
            }
            // The second refusal in a row pauses the tries: the count restarts after that session.
            if (refusal != null && refusal["c"] == 2 && start == refusal["s"]) {
                st["n"] = 0;
            }
        }
    }

    // A failed try (a heavier first set under the range, any other set back at the weight of before) keeps what
    // the first set did there; alone, it changes nothing.
    function keepRounds(st as Dictionary, e as Dictionary, now as Dictionary) as Void {
        var was = st.hasKey("r") ? (st["r"] as Dictionary)[1] as Array? : null;
        var first = now[1] as Array?;
        if (was != null && first != null && e.hasKey("lo") && (first[0] as Number) < (e["lo"] as Number)
                && was[1] != null && first[1] != null
                && (first[1] as Numeric).toFloat() > (was[1] as Numeric).toFloat() + 0.01) {
            var keys = now.keys();
            for (var i = 0; i < keys.size(); i++) {
                if (keys[i] != 1 && !sameWeight((now[keys[i]] as Array)[1], was[1])) {
                    st["r"] = now;
                    return;
                }
            }
            if (now.size() == 1) {
                return;
            }
            now[1] = was;
        }
        st["r"] = now;
    }

    // More than three weeks without the exercise. Unknown, such as after a reinstall, is not stale.
    function isStale(state as Dictionary?, now as Number) as Boolean {
        return state != null && state.hasKey("at") && now - (state["at"] as Number) > STALE_S;
    }

    // Whether the exercise has earned a try of the next load. `e` is its program entry, `w` its working weight.
    function mayTry(e as Dictionary, w as Float?, state as Dictionary?, now as Number) as Boolean {
        if (state == null || w == null || isStale(state, now)) {
            return false;
        }
        // Only lifts the program takes within a rep of failure: that leaves out holds, calves and Face pull.
        if (!e.hasKey("hi") || !e.hasKey("inc") || !e.hasKey("rir") || (e["rir"] as Number) >= 2) {
            return false;
        }
        var added = e.hasKey("add");
        if (!added && w <= 0.0) {
            return false;
        }
        if (!state.hasKey("l") || !state.hasKey("t") || (state["n"] as Number) < STALLED_SESSIONS
                || (state["t"] as Number) < (state["b"] as Number) - 1) {
            return false;
        }
        var last = state["l"] as Array<Number>;
        for (var i = 0; i < last.size(); i++) {
            if (last[i] < (e["lo"] as Number)) {
                return false;
            }
        }
        // Added load sits on top of the body's weight, so its step is always a small one.
        return added || (e["inc"] as Numeric).toFloat() <= w * BIG_STEP + 0.001 || last[0] >= (e["hi"] as Number);
    }
}
