import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

// Intent: the watch keeps a copy of its working loads on the server and an emptied app takes it back, so loads
// never silently restart at the program's start loads. FakeNet and the helpers are those of SyncTests.mc.

// A copy of GET /v1/loads, on exercises of the author's program, cut in two pages.
(:testhelper)
function serverWithCopy() as FakeNet {
    var net = serverWithPlan(7);
    net.routes["GET /v1/plan"] = [404, {"error" => "no plan yet"}];
    net.routes["GET /v1/loads"] = [
        [200, {"id" => 12, "rot" => 2, "x" => {"A.developpe-couche-halteres" => {"w" => 32, "l" => [8, 7, 7], "lw" => 32, "p" => false}},
               "next" => 1}],
        [200, {"id" => 12, "rot" => 2, "x" => {"A.squat" => {"w" => 87.5, "h" => "+2.5 kg, repars a 6 reps", "p" => true},
               "A.exercice-retire" => {"w" => 14}}, "next" => null}],
        // what is read back after the watch has sent its own copy
        [200, {"id" => 13, "rot" => 2, "x" => {"A.developpe-couche-halteres" => {"w" => 32, "l" => [8, 7, 7], "lw" => 32, "p" => false},
               "A.squat" => {"w" => 87.5, "h" => "+2.5 kg, repars a 6 reps", "p" => true},
               "A.exercice-retire" => {"w" => 14}}, "next" => null}]];
    net.routes["POST /v1/loads"] = [201, {"id" => 13}];
    return net;
}

(:testhelper)
function sentTo(net as FakeNet, path as String) as Dictionary? {
    for (var i = 0; i < net.sent.size(); i++) {
        if (path.equals((net.sent[i]["verb"] as String) + " " + (net.sent[i]["path"] as String))) {
            return net.sent[i]["params"] as Dictionary;
        }
    }
    return null;
}

(:testhelper)
function benchSession() as Void {
    var w = new Workout("A");
    w.setWeight("A.developpe-couche-halteres", 28.0);
    logReps(w, "A.developpe-couche-halteres", [8, 8, 8]);
    w.finish(true);
}

(:test)
function testASavedSessionSendsTheCopyAndReadsItBack(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    Loads.restore({"x" => {}});              // a new owner: the server had nothing
    var net = new FakeNet();
    net.routes["POST /v1/workouts"] = [201, {"id" => 1, "duplicate" => false}];
    onlineWith(net);
    benchSession();
    net.pump();
    assertList(net.paths(), ["POST /v1/workouts", "POST /v1/loads", "GET /v1/loads"]);
    var body = sentTo(net, "POST /v1/loads") as Dictionary;
    Test.assertEqual(body["rot"], 1);
    var bench = (body["x"] as Dictionary)["A.developpe-couche-halteres"] as Dictionary;
    Test.assertEqual(bench["w"], 30.0);
    Test.assertEqual(bench["lw"], 28.0);
    assertList(bench["l"] as Array, [8, 8, 8]);
    Test.assertEqual(bench["h"], "+2 kg, repars a 6 reps");
    Test.assertEqual(bench["p"], true);
    Test.assertEqual((net.sent[2]["params"] as Dictionary)["id"], 1);      // the copy just stored, not a later one
    Test.assertEqual((loadsLine() as Array)[1], "Charges 6/6 ok");
    offline();
    return true;
}

(:test)
function testAValueThatDiffersOnTheServerIsCounted(logger as Test.Logger) as Boolean {
    setUpStore();
    benchSession();
    var net = new FakeNet();
    net.routes["POST /v1/workouts"] = [201, {"id" => 1, "duplicate" => false}];
    // the server's answer: the bench load is not the one sent, and JSON gave the last load back as an integer
    net.routes["GET /v1/loads"] = [200, {"id" => 1, "rot" => 1, "x" => {"A.developpe-couche-halteres" =>
        {"w" => 28, "l" => [8, 8, 8], "lw" => 28, "h" => "+2 kg, repars a 6 reps", "p" => true}}, "next" => null}];
    net.routes["POST /v1/loads"] = [201, {"id" => 1}];
    onlineWith(net);
    syncAfterSave();
    net.pump();
    Test.assertEqual((loadsLine() as Array)[1], "Charges 5/6 differentes");
    offline();
    return true;
}

(:test)
function testOnlyAStoreThatStartsEmptyWaitsForItsLoads(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    Test.assert(Loads.pending());
    setUpStore();
    Store.setWeight("A.squat", 82.5);        // an app updated in place, before it ever sent a copy
    Loads.detect();
    Test.assert(!Loads.pending());
    setUpStore();
    Application.Storage.setValue("rot", 1);
    Loads.detect();
    Test.assert(!Loads.pending());
    return true;
}

(:test)
function testAnEmptyAppSendsNoCopy(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    var net = serverWithPlan(7);
    net.routes["GET /v1/plan"] = [404, {"error" => "no plan yet"}];
    onlineWith(net);
    syncNow();                               // the server has nothing either
    net.pump();
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/loads", "GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit",
        "GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit"]);
    Test.assert(!Loads.pending());
    offline();
    return true;
}

(:test)
function testAnEmptiedAppTakesEveryPageBackBeforeAnythingElse(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    var net = serverWithCopy();
    onlineWith(net);
    syncNow();
    net.pump();
    assertList(net.paths(), ["GET /v1/loads", "GET /v1/loads", "GET /v1/plan", "GET /v1/today", "GET /v1/today/run.fit",
        "POST /v1/loads", "GET /v1/loads"]);
    var second = net.sent[1]["params"] as Dictionary;
    Test.assertEqual(second["id"], 12);
    Test.assertEqual(second["offset"], 1);
    Test.assert(!Loads.pending());
    var w = new Workout("A");
    Test.assertEqual(w.weightOf("A.developpe-couche-halteres"), 32.0);
    Test.assertEqual(w.weightOf("A.squat"), 87.5);
    assertList(Store.getLast("A.developpe-couche-halteres"), [8, 7, 7]);
    Test.assertEqual(Store.getHint("A.squat"), "+2.5 kg, repars a 6 reps");
    Test.assert(Store.valuesOf("A.squat")["p"] == true);
    Test.assertEqual(Store.nextSession(), "C");
    // an exercise the program no longer has stays in the copy
    var sent = (sentTo(net, "POST /v1/loads") as Dictionary)["x"] as Dictionary;
    Test.assertEqual((sent["A.exercice-retire"] as Dictionary)["w"], 14.0);
    Test.assertEqual((loadsLine() as Array)[1], "Charges 9/9 ok");
    offline();
    return true;
}

(:test)
function testASessionStartedBeforeTheLoadsAreBackNeverReplacesTheCopy(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    var net = new FakeNet();
    net.everything = -104;                   // phone out of reach
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assert(Loads.pending());
    Test.assertEqual((loadsLine() as Array)[1], "Charges a recuperer");
    benchSession();                          // started anyway, on the start loads
    net.pump();
    assertList(net.paths(), ["GET /v1/loads", "GET /v1/loads"]);      // nothing goes up without the loads
    Test.assertEqual((Store.getHistory(0) as Dictionary)["loads_pending"], true);
    var up = serverWithCopy();
    onlineWith(up);
    syncNow();
    up.pump();
    Test.assertEqual((sentTo(up, "POST /v1/workouts") as Dictionary)["loads_pending"], true);
    var sent = sentTo(up, "POST /v1/loads") as Dictionary;
    Test.assertEqual(((sent["x"] as Dictionary)["A.developpe-couche-halteres"] as Dictionary)["w"], 32.0);
    Test.assertEqual(sent["rot"], 1);        // the session done meanwhile still counts in the rotation
    offline();
    return true;
}

(:test)
function testLoadsAreNotWrittenUnderARunningSession(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    var net = serverWithCopy();
    onlineWith(net);
    gInSession = true;
    syncNow();
    net.pump();
    Test.assert(Loads.pending());
    Test.assert(Store.getLast("A.developpe-couche-halteres") == null);
    Test.assert(sentTo(net, "POST /v1/loads") == null);
    offline();
    return true;
}

(:test)
function testAnUnreadableCopyIsNotTaken(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    var net = serverWithPlan(7);
    net.routes["GET /v1/loads"] = [200, {"id" => 3, "x" => {"A.squat" => {"w" => "80"}}, "next" => null}];
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assert(Loads.pending());
    Test.assertEqual(syncEngine().status, ST_ERROR);
    Test.assertEqual(Program.version(), 7);  // the rest of the sync still ran
    Test.assert(sentTo(net, "POST /v1/loads") == null);
    offline();
    return true;
}

(:test)
function testAnExerciseANewPlanDropsStaysInTheCopy(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    Loads.restore({"x" => {}});
    var net = serverWithPlan(8);                     // the plan that drops the exercise, made of the built-in sessions
    var old = servedSession("A", "Full Body A - Ancien");
    var exercises = old["ex"] as Dictionary;
    exercises["A.exercice-du-plan-7"] = {"inc" => 2.0};
    Program.stage(7, "A", old);
    Program.commit(7, ["A"], ["Full Body A - Ancien"], ["A"]);
    Store.setWeight("A.exercice-du-plan-7", 14.0);   // saved, and never sent yet
    onlineWith(net);
    syncNow();
    net.pump();
    Test.assertEqual(Program.version(), 8);
    var sent = (sentTo(net, "POST /v1/loads") as Dictionary)["x"] as Dictionary;
    Test.assertEqual((sent["A.exercice-du-plan-7"] as Dictionary)["w"], 14.0);
    offline();
    return true;
}

// Intent: the line about the loads never pushes the home screen onto the START hint.
(:test)
function testTheHomeScreenGivesUpLinesRatherThanOverlapTheHint(logger as Test.Logger) as Boolean {
    var dc = (Graphics.createBufferedBitmap({:width => 454, :height => 454}).get() as Graphics.BufferedBitmap).getDc();
    var fh = dc.getFontHeight(Graphics.FONT_XTINY);
    // the longest cardio of the author's agendas (2027-01-23), then a short day
    var days = [
        [{"kind" => "cardio", "modality" => "class", "name" => "Cours collectif haute intensite (RPM, Hyrox...)",
          "duration_min" => 45, "target" => {"zone" => 4}}],
        []
    ];
    for (var d = 0; d < days.size(); d++) {
        setUpStore();
        Store.setWeight("A.squat", 82.5);
        onlineWith(new FakeNet());
        Today.save(Fmt.localDate(), 7, null, days[d]);
        syncEngine().check = [56, 57];
        syncEngine().status = ST_OFFLINE;
        var rows = new StartView().rows(dc);
        Test.assert(Fmt.fits(dc, rows, 30 + fh, dc.getHeight() - 30 - 2 * fh, 8));
        var texts = "";
        for (var i = 0; i < rows.size(); i++) {
            texts += (rows[i] as Array)[2] + "|";
        }
        Test.assert(texts.find("Charges 56/57 differentes") != null);
        Test.assertEqual(texts.find(syncLabel()) == null, d == 0);
        offline();
    }
    return true;
}

// Intent: one cable install is enough, the app hands its server values to the private beta on the watch.
(:test)
function testTheBetaTakesTheHandedValuesOnlyWhenItHasNone(logger as Test.Logger) as Boolean {
    setUpStore();
    Test.assertEqual(Handoff.address("08ea8c954f8c4112bc950e5ac2c82347"), "manifest-id://08ea8c95-4f8c-4112-bc95-0e5ac2c82347");
    var handed = {"serverUrl" => "https://wtfo.test", "watchToken" => "watch-bearer", "cfAccessId" => "abc.access",
                  "cfAccessSecret" => "access-secret"};
    var empty = {"serverUrl" => "", "watchToken" => "", "cfAccessId" => "", "cfAccessSecret" => ""};
    gConfigOverride = empty;
    gBuiltInOverride = empty;                // the beta package is built with no value
    Handoff.receive({"serverUrl" => "http://wtfo.test", "watchToken" => "watch-bearer"});   // not over HTTPS
    Test.assert(!Config.ready());
    Handoff.receive(handed);
    Test.assert(Config.ready());
    Test.assertEqual(Config.baseUrl(), "https://wtfo.test");
    Test.assertEqual(Config.headers(false)["CF-Access-Client-Secret"], "access-secret");
    Test.assertEqual(Handoff.values()["watchToken"], "watch-bearer");
    setUpStore();
    gConfigOverride = empty;
    gBuiltInOverride = {"serverUrl" => "https://own.test", "watchToken" => "own", "cfAccessId" => "", "cfAccessSecret" => ""};
    Handoff.receive(handed);
    Test.assertEqual(Config.baseUrl(), "https://own.test");
    offline();
    return true;
}
