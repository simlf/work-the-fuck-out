import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

// The run hand-off to native Run. PersistedContent objects cannot be made in a test: FakeShelf stands in
// for the watch's workouts and System.exitTo, FakeList for the list a download or a listing answers with.

(:testhelper)
class FakeList {
    var left as Array;

    function initialize(items as Array) {
        left = items.slice(0, items.size());
    }

    function next() as Object? {
        if (left.size() == 0) {
            return null;
        }
        var w = left[0];
        left = left.slice(1, left.size());
        return w;
    }
}

(:testhelper)
class FakeWorkout {
    var id as Number;
    var shelf as FakeShelf;

    function initialize(s as FakeShelf, n as Number) {
        shelf = s;
        id = n;
    }

    function getId() as Number {
        return id;
    }

    function toIntent() as String {
        if (shelf.refuses) {
            throw new Refusal();
        }
        return "intent " + id.toString();
    }

    function remove() as Void {
        shelf.drop(id);
    }
}

(:testhelper)
class Refusal extends Lang.Exception {
    function initialize() {
        Exception.initialize();
    }
}

(:testhelper)
class FakeShelf {
    var owned as Array = [];
    var launched as Array = [];

    function initialize() {
    }

    function add(id as Number) as FakeWorkout {
        var w = new FakeWorkout(self, id);
        owned.add(w);
        return w;
    }

    function drop(id as Number) as Void {
        var left = [];
        for (var i = 0; i < owned.size(); i++) {
            if ((owned[i] as FakeWorkout).id != id) {
                left.add(owned[i]);
            }
        }
        owned = left;
    }

    function ids() as Array {
        var out = [];
        for (var i = 0; i < owned.size(); i++) {
            out.add((owned[i] as FakeWorkout).id);
        }
        return out;
    }

    function list() as FakeList {
        return new FakeList(owned);
    }

    var refuses as Boolean = false;

    function exit(intent as Object) as Void {
        launched.add(intent);
    }

    function install() as Void {
        gAppWorkouts = method(:list);
        gExit = method(:exit);
    }
}

// A run of the author's agenda (profiles/author/agendas/agenda_2026-12-07.json), as GET /v1/today serves it.
(:testhelper)
const RUN_NOTE = "30 a 40 min, FC sous 150, 7 km maximum (sandales). En fin de course : 4 a 6 lignes droites de 20 s, recup marche 40 s. Douleur au pied, mollet ou tendon d'Achille : on coupe.";

(:testhelper)
function authorRun() as Dictionary {
    return {"kind" => "run", "type" => "easy", "id" => "2026-12-15-easy-run", "name" => "Course facile + lignes droites",
            "duration_min" => 35, "max_distance_m" => 7000, "target" => {"hr_bpm" => [110, 150]}, "required" => true,
            "note" => RUN_NOTE};
}

(:testhelper)
function todayAnswer(updated as String?, items as Array) as Array {
    return [200, {"date" => Fmt.localDate(), "plan_version" => 7, "updated_at" => updated, "items" => items}];
}

(:testhelper)
function screen() as Graphics.Dc {
    return (Graphics.createBufferedBitmap({:width => 454, :height => 454}).get() as Graphics.BufferedBitmap).getDc();
}

// The server with a run today, answering the file route with one workout the watch then owns.
(:testhelper)
function serverWithRunFile(shelf as FakeShelf, id as Number) as FakeNet {
    var net = serverWithPlan(7);
    net.routes["GET /v1/today/run.fit"] = [200, new FakeList([shelf.add(id)])];
    shelf.install();
    return net;
}

(:test)
function testSyncDownloadsTodaysRunFileAfterTheAgenda(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/plan/sessions/A", "GET /v1/plan/sessions/B", "GET /v1/today", "GET /v1/today/run.fit"]);
    var asked = net.sent[4];
    var date = Fmt.localDate();
    Test.assertEqual((asked["params"] as Dictionary)["date"], date);
    Test.assertEqual(asked["type"], Communications.HTTP_RESPONSE_CONTENT_TYPE_FIT);
    var h = asked["headers"] as Dictionary;
    Test.assertEqual(h["Authorization"], "Bearer watch-bearer");
    Test.assertEqual(h["CF-Access-Client-Id"], "abc.access");
    Test.assertEqual(h["CF-Access-Client-Secret"], "access-secret");
    Test.assertEqual(RunFile.workout(date).getId(), 41);
    Test.assertEqual(syncEngine().status, ST_OK);
    offline();
    return true;
}

(:test)
function testADayWithoutARunAsksForNoFile(logger as Test.Logger) as Boolean {
    setUpStore();
    var net = serverWithPlan(7);
    net.routes["GET /v1/today"] = todayAnswer(null, [{"kind" => "cardio", "modality" => "swim", "duration_min" => 30}]);
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/plan", "GET /v1/plan/sessions/A", "GET /v1/plan/sessions/B", "GET /v1/today"]);
    offline();
    return true;
}

// Missing route or run (404) and the empty list Garmin reports for a missing file drop the run's earlier file;
// a failed request leaves it. Either way the sync succeeds and the waiting session still goes up.
(:test)
function testAnAnswerWithoutAFileDropsItAndAFailureKeepsIt(logger as Test.Logger) as Boolean {
    var answers = [[404, null], [200, new FakeList([])], [200, []], [200, null], [-104, null], [500, null]];
    var kept = [false, false, false, false, true, true];
    for (var i = 0; i < answers.size(); i++) {
        setUpStore();
        var shelf = new FakeShelf();
        var net = serverWithRunFile(shelf, 41);
        onlineWith(net);
        syncNow();
        net.pump();                                   // a file from earlier in the day
        Test.assert(RunFile.workout(Fmt.localDate()) != null);
        net.everything = 500;
        doneSession("A");                             // waits: its upload fails for now
        net.pump();
        net.everything = null;
        net.routes["GET /v1/today/run.fit"] = answers[i];
        syncNow();
        net.pump();
        Test.assertEqual(RunFile.workout(Fmt.localDate()) != null, kept[i]);
        Test.assertEqual(Store.pending().size(), 0);
        Test.assertEqual(syncEngine().status, ST_OK);
        Test.assert(!syncEngine().running);
        offline();
    }
    return true;
}

// The coach changes today's run after its file was downloaded, and the new file does not arrive: the earlier
// workout must not start under the new line and note, nor from a note opened before the change.
(:test)
function testAChangedRunNeverStartsTheEarlierWorkout(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);
    net.routes["GET /v1/today"] = todayAnswer("2026-12-29T06:00:00.000Z", [authorRun()]);
    onlineWith(net);
    syncNow();
    net.pump();
    var date = Fmt.localDate();
    var open = new RunNoteView(date, Today.run(Today.items(date)) as Dictionary);
    var dc = screen();
    open.onUpdate(dc);
    var longer = authorRun();
    longer["duration_min"] = 40;
    net.routes["GET /v1/today"] = todayAnswer("2026-12-29T09:00:00.000Z", [longer]);
    net.routes["GET /v1/today/run.fit"] = [-104, null];
    syncNow();
    net.pump();
    Test.assert(RunFile.workout(date) == null);
    Test.assert(!runFocused(date));
    for (var p = 0; p < open.pages; p++) {
        open.select();
    }
    Test.assertEqual(shelf.launched.size(), 0);
    open.onUpdate(dc);
    Test.assertEqual(open.footer, "Course modifiee");
    // the new file arrives: offered again, but the note read before the change still hands nothing over
    net.routes["GET /v1/today/run.fit"] = [200, new FakeList([shelf.add(42)])];
    syncNow();
    net.pump();
    Test.assertEqual(RunFile.workout(date).getId(), 42);
    open.select();
    Test.assertEqual(shelf.launched.size(), 0);
    var fresh = new RunNoteView(date, Today.run(Today.items(date)) as Dictionary);
    fresh.onUpdate(dc);
    for (var p = 0; p < fresh.pages; p++) {
        fresh.select();
    }
    assertList(shelf.launched, ["intent 42"]);
    offline();
    return true;
}

// The watch itself refuses the hand-over of an unchanged run: the note screen says so, not that the run changed.
(:test)
function testAWatchRefusingTheHandOverSaysSo(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);
    net.routes["GET /v1/today"] = todayAnswer("2026-12-29T06:00:00.000Z", [authorRun()]);
    shelf.refuses = true;
    onlineWith(net);
    syncNow();
    net.pump();
    var date = Fmt.localDate();
    var view = new RunNoteView(date, Today.run(Today.items(date)) as Dictionary);
    var dc = screen();
    view.onUpdate(dc);
    for (var p = 0; p < view.pages; p++) {
        view.select();
    }
    view.onUpdate(dc);
    Test.assertEqual(view.footer, "Envoi refuse");
    offline();
    return true;
}

// The longest run title the watch can build is wider than the round screen is at the top: it takes two lines.
(:test)
function testALongRunTitleIsWrappedOnTheNoteScreen(logger as Test.Logger) as Boolean {
    setUpStore();
    var date = Fmt.localDate();
    var run = authorRun();
    run["type"] = "long";
    run["duration_min"] = 60;
    Today.save(date, 7, null, [run]);
    var view = new RunNoteView(date, Today.run(Today.items(date)) as Dictionary);
    view.onUpdate(screen());
    assertList(view.headLines, ["Course sortie longue", "60 min", "FC 110-150  max 7 km"]);
    return true;
}

(:test)
function testOfflineKeepsTheFileAlreadyOnTheWatch(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);
    onlineWith(net);
    syncNow();
    net.pump();
    net.everything = -104;
    syncNow();
    net.pump();
    Test.assertEqual(RunFile.workout(Fmt.localDate()).getId(), 41);
    // yesterday's file starts nothing today
    Test.assert(RunFile.workout("2000-01-01") == null);
    offline();
    return true;
}

(:test)
function testStartStaysOnTheStrengthSessionUntilUpPicksTheRun(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);        // strength session B and a run today
    onlineWith(net);
    var date = Fmt.localDate();
    var home = new StartDelegate();
    Test.assert(!home.onPreviousPage());           // nothing to pick without a file
    syncNow();
    net.pump();
    Test.assert(!runFocused(date));
    gView = null;
    home.onSelect();                               // the strength session, as before the run had a file
    Test.assert(gView != null);
    Test.assertEqual((gView as WorkoutView).w.id, "B");
    (gView as WorkoutView).w.finish(false);
    Test.assertEqual(shelf.launched.size(), 0);
    Test.assert(home.onPreviousPage());
    Test.assert(runFocused(date));
    gView = null;
    home.onSelect();                               // this run has no note: handed over at once
    assertList(shelf.launched, ["intent 41"]);
    Test.assert(gView == null);
    Test.assert(home.onPreviousPage());
    Test.assert(!runFocused(date));
    offline();
    return true;
}

(:test)
function testStartIsOnTheRunLineOnADayWithOnlyARun(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);
    net.routes["GET /v1/today"] = todayAnswer(null, [authorRun()]);
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assert(runFocused(Fmt.localDate()));
    offline();
    return true;
}

// The workout file keeps only the start of the note: every word of it, the stop-on-pain sentence included, is shown
// on the watch before the run is handed over.
(:test)
function testTheWholeNoteIsShownBeforeTheHandOver(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    var net = serverWithRunFile(shelf, 41);
    shelf.add(12);                                 // an older workout of the app: not the one to start
    net.routes["GET /v1/today"] = todayAnswer(null, [authorRun()]);
    onlineWith(net);
    syncNow();
    net.pump();
    var date = Fmt.localDate();
    var view = new RunNoteView(date, Today.run(Today.items(date)) as Dictionary);
    view.select();                                 // not drawn yet: nothing happens
    Test.assertEqual(shelf.launched.size(), 0);
    var dc = screen();
    var shown = "";
    view.onUpdate(dc);
    Test.assert(view.pages > 1);
    for (var p = 0; p < view.pages; p++) {
        var lines = view.pageLines();
        for (var i = 0; i < lines.size(); i++) {
            shown = shown.length() == 0 ? lines[i] : shown + " " + lines[i];
        }
        Test.assertEqual(shelf.launched.size(), 0);
        view.select();                             // turns the page, and from the last one hands over
        view.onUpdate(dc);
    }
    Test.assertEqual(shown, RUN_NOTE);
    assertList(shelf.launched, ["intent 41"]);
    offline();
    return true;
}

(:test)
function testPastDaysWorkoutsAreRemovedAndOnlyThose(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    shelf.install();
    for (var id = 1; id <= 4; id++) {
        shelf.add(id);
    }
    shelf.add(9);                                  // owned by the app, but never recorded as a day's file
    RunFile.keep("2026-12-08", null, new FakeList([new FakeWorkout(shelf, 1)]));
    RunFile.keep("2026-12-12", null, new FakeList([new FakeWorkout(shelf, 2)]));
    RunFile.keep("2026-12-15", null, new FakeList([new FakeWorkout(shelf, 3)]));
    Test.assert(RunFile.handOver("2026-12-15", null) == false);   // no agenda for that day any more
    Today.save("2026-12-15", 7, null, [authorRun()]);
    Test.assert(RunFile.handOver("2026-12-15", null));
    RunFile.keep("2026-12-19", null, new FakeList([new FakeWorkout(shelf, 4)]));
    RunFile.prune("2026-12-19");
    assertList(shelf.ids(), [3, 4, 9]);            // 3 was just handed to Run, 4 is today's
    // the next hand-over releases it
    Today.save("2026-12-19", 7, null, [authorRun()]);
    Test.assert(RunFile.handOver("2026-12-19", null));
    RunFile.prune("2026-12-20");
    assertList(shelf.ids(), [4, 9]);
    return true;
}

// The simulator stores a same-named download over the earlier workout, under its id: it is then the newer day's.
(:test)
function testAWorkoutReusedByALaterDayIsNotRemovedAsPast(logger as Test.Logger) as Boolean {
    setUpStore();
    var shelf = new FakeShelf();
    shelf.install();
    var w = shelf.add(24);
    RunFile.keep("2026-12-08", null, new FakeList([w]));
    RunFile.keep("2026-12-15", null, new FakeList([w]));
    RunFile.prune("2026-12-15");
    assertList(shelf.ids(), [24]);
    RunFile.prune("2026-12-16");
    assertList(shelf.ids(), []);
    return true;
}
