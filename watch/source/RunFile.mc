import Toybox.Application;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;

// Today's run as a Garmin workout file (GET /v1/today/run.fit): the watch keeps the downloaded file among its own
// workouts, and native Run starts it through System.exitTo.
//
// Stored values:
//   "rf"  {"d": date, "u": updated_at, "id": workout id}
//                                            the workout the run line of that date starts, while the day's agenda
//                                            still has the updated_at it was downloaded under
//   "rfo" [{"d": date, "id": workout id}]    every workout downloaded and not yet removed
//   "rfh" workout id                         the last one handed to Run
// A workout is only ever found by its id among those the app owns, never by name: the watch cuts names.

// Test hooks: stand-ins for PersistedContent.getAppWorkouts and System.exitTo.
var gAppWorkouts as Method? = null;
var gExit as Method? = null;

module RunFile {
    // Every workout on the watch that this app owns. Empty on a watch that cannot say.
    function owned() as Array {
        var out = [];
        try {
            var list = gAppWorkouts;
            var it = null;
            if (list != null) {
                it = list.invoke();
            } else if (Toybox has :PersistedContent && PersistedContent has :getAppWorkouts) {
                it = PersistedContent.getAppWorkouts();
            }
            if (it != null) {
                var w = it.next();
                while (w != null) {
                    out.add(w);
                    w = it.next();
                }
            }
        } catch (e) {
            trace("workouts could not be listed");
        }
        return out;
    }

    // What the download answered with. Anything but a list holding a workout counts as no file: a missing
    // file can arrive as answer 200 with an empty list.
    function keep(date as String, updated, data) as Void {
        if (data == null || !(data has :next)) {
            return;
        }
        try {
            var w = data.next();
            var first = true;
            while (w != null) {
                var id = w.getId();
                var all = records();
                all.add({"d" => date, "id" => id});
                Application.Storage.setValue("rfo", unique(all));
                if (first) {
                    Application.Storage.setValue("rf", {"d" => date, "u" => updated, "id" => id});
                    first = false;
                }
                w = data.next();
            }
        } catch (e) {
            trace("downloaded workout could not be read");
        }
    }

    // The run line stops offering a start; the workout itself stays until its day is past.
    function forget() as Void {
        Application.Storage.deleteValue("rf");
    }

    // The workout the run line of `date` can start, or null: none downloaded, no run that day any more, the
    // agenda changed since the download, or the workout is gone from the watch.
    function workout(date as String) {
        var rf = Application.Storage.getValue("rf");
        if (!(rf instanceof Dictionary) || !date.equals((rf as Dictionary)["d"]) || Today.run(Today.items(date)) == null
                || !same((rf as Dictionary)["u"], Today.updatedAt(date))) {
            return null;
        }
        var mine = owned();
        for (var i = 0; i < mine.size(); i++) {
            if (mine[i].getId() == (rf as Dictionary)["id"]) {
                return mine[i];
            }
        }
        return null;
    }

    function same(a, b) as Boolean {
        return a == null ? b == null : a.equals(b);
    }

    // Asks the watch to open Run with that day's workout, as long as the agenda is still the one `shown` (its
    // updated_at) that the person read. False when it is not, there is nothing to hand over or the watch refuses.
    function handOver(date as String, shown) as Boolean {
        var w = workout(date);
        if (w == null || !same(shown, Today.updatedAt(date))) {
            return false;
        }
        try {
            Application.Storage.setValue("rfh", w.getId() as Number);
            var intent = w.toIntent();
            var exit = gExit;
            if (exit != null) {
                exit.invoke(intent);
            } else {
                System.exitTo(intent);
            }
            return true;
        } catch (e) {
            trace("hand-over refused");
            return false;
        }
    }

    // Removes the workouts downloaded for days before `today`. Only those the app can list as its own are
    // touched (a reinstalled app no longer lists its earlier ones, so they stay). The last one handed to Run is
    // kept: it may still be running.
    function prune(today as String) as Void {
        var all = records();
        var handed = Application.Storage.getValue("rfh");
        var mine = owned();
        var left = [] as Array<Dictionary>;
        for (var i = 0; i < all.size(); i++) {
            var id = all[i]["id"] as Number;
            if ((all[i]["d"] as String).compareTo(today) >= 0 || (handed != null && id == handed)) {
                left.add(all[i]);
                continue;
            }
            for (var k = 0; k < mine.size(); k++) {
                try {
                    if (mine[k].getId() == id) {
                        mine[k].remove();
                    }
                } catch (e) {
                    left.add(all[i]);   // tried again at the next sync
                }
            }
        }
        Application.Storage.setValue("rfo", left);
    }

    function records() as Array<Dictionary> {
        var v = Application.Storage.getValue("rfo");
        return v instanceof Array ? v as Array<Dictionary> : [] as Array<Dictionary>;
    }

    // One record per id, the latest date winning: a same-named download can reuse the workout the watch already
    // has, and it then belongs to the newer day.
    function unique(all as Array<Dictionary>) as Array<Dictionary> {
        var out = [] as Array<Dictionary>;
        for (var i = 0; i < all.size(); i++) {
            var later = false;
            for (var k = i + 1; k < all.size(); k++) {
                if (all[k]["id"] == all[i]["id"]) {
                    later = true;
                }
            }
            if (!later) {
                out.add(all[i]);
            }
        }
        return out;
    }
}
