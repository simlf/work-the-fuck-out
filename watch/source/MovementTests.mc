import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// The exercise drawings and the "Voir le mouvement" page, as the owner approved them (show the drawings on the
// watch, warm-ups first): the set screens stay, the pause menu opens the page, a superset asks which exercise,
// and on a rest the page shows the coming exercise and closes when the rest ends.

(:testhelper)
function viewAt(id as String, type as String, key as String) as WorkoutView {
    var w = new Workout(id);
    while (!((w.step()["t"] as String).equals(type) && (w.step()["x"] as String).equals(key))) {
        w.advance();
    }
    return new WorkoutView(w);
}

(:testhelper)
function shownNames(v as WorkoutView) as Array<String> {
    var steps = v.movements();
    var out = [] as Array<String>;
    for (var i = 0; i < steps.size(); i++) {
        out.add(v.stepName(steps[i]));
    }
    return out;
}

(:testhelper)
function assertNames(v as WorkoutView, expected as Array<String>) as Void {
    var names = shownNames(v);
    Test.assertEqual(names.size(), expected.size());
    for (var i = 0; i < expected.size(); i++) {
        Test.assertEqual(names[i], expected[i]);
    }
}

// "Map both Jumping jacks and the rope it replaces": the program changes separately, by sync.
(:test)
function testDrawingsByProgramName(logger as Test.Logger) as Boolean {
    Test.assertEqual((Drawings.of("Squat") as Array).size(), 3);
    Test.assert(Drawings.of("Jumping jacks") != null);
    Test.assert(Drawings.of("Corde a sauter (ou shadow boxing)") != null);
    Test.assert(Drawings.of("Exercice inconnu") == null);
    return true;
}

(:test)
function testSupersetOffersBothExercises(logger as Test.Logger) as Boolean {
    setUpStore();
    var v = viewAt("A", "s", "A.tractions-lestees");
    assertNames(v, ["Tractions lestees", "Developpe couche halteres"] as Array<String>);
    var steps = v.movements();
    Test.assertEqual(v.loadLine(steps[0]), "+7.5 kg x5-7");
    Test.assertEqual(v.loadLine(steps[1]), "30 kg/main x6-8");
    return true;
}

(:test)
function testNoMovementWhereThereIsNoSet(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var v = new WorkoutView(w);
    Test.assertEqual(v.movements().size(), 0);   // a warm-up step draws it already
    Test.assert(w.skipBlock());
    Test.assertEqual(v.movements().size(), 0);   // the block intro
    var log = viewAt("A", "s", "A.tractions-lestees");
    log.select();
    Test.assertEqual(log.mode, MODE_LOG);
    Test.assertEqual(log.movements().size(), 0);
    return true;
}

(:test)
function testNoEntryForAnExerciseWithoutADrawing(logger as Test.Logger) as Boolean {
    setUpStore();
    var v = viewAt("A", "s", "A.tractions-lestees");
    var first = v.w.ex["A.tractions-lestees"] as Dictionary;
    first["n"] = "Exercice inconnu";
    assertNames(v, ["Developpe couche halteres"] as Array<String>);
    var second = v.w.ex["A.developpe-couche-halteres"] as Dictionary;
    second["n"] = "Autre inconnu";
    Test.assertEqual(v.movements().size(), 0);
    return true;
}

// A ramp set shows its own load, not the working one.
(:test)
function testMovementOnARampShowsItsLoad(logger as Test.Logger) as Boolean {
    setUpStore();
    var v = viewAt("A", "r", "A.developpe-couche-halteres");
    var steps = v.movements();
    Test.assertEqual(v.loadLine(steps[1]), "14 kg/main x6");   // 50% of 30, on the 2 kg step
    return true;
}

// After the last round of one superset exercise it is still offered, with what it asked for.
(:test)
function testSupersetKeepsTheFinishedExercise(logger as Test.Logger) as Boolean {
    setUpStore();
    var v = viewAt("A", "s", "A.developpe-couche-halteres");
    while (v.w.step()["rd"] != 3) {
        v.w.advance();
        while (!(v.w.step()["x"] as String).equals("A.developpe-couche-halteres")) {
            v.w.advance();
        }
    }
    assertNames(v, ["Tractions lestees", "Developpe couche halteres"] as Array<String>);
    return true;
}

(:test)
function testMovementFollowsASwap(logger as Test.Logger) as Boolean {
    setUpStore();
    var v = viewAt("A", "s", "A.tractions-lestees");
    var alt = v.w.alternativesOf("A.developpe-couche-halteres")[0];
    var name = (v.w.ex[alt] as Dictionary)["n"] as String;
    v.swap("A.developpe-couche-halteres", alt);
    assertNames(v, ["Tractions lestees", name] as Array<String>);
    return true;
}

// The rest before a block shows that block's exercises.
(:test)
function testMovementOnABlockPreviewRest(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    while (!((w.step()["t"] as String).equals("i") && (w.step()["b"] as String).equals("A2"))) {
        w.advance();
    }
    w.idx -= 1;
    var v = new WorkoutView(w);
    v.startCountdown(120, MODE_REST);
    assertNames(v, ["Squat", "Rowing buste supporte"] as Array<String>);
    Test.assertEqual(v.w.steps[v.movements()[0]]["t"], "r");   // the next set of it is its first warm-up
    return true;
}

// The end of a rest closes the page onto the next step; until then the page stays, its countdown running.
(:test)
function testTheEndOfARestClosesThePage(logger as Test.Logger) as Boolean {
    setUpStore();
    var v = viewAt("A", "s", "A.tractions-lestees");
    v.startCountdown(15, MODE_REST);
    var page = new MovementView(v, v.movements()[0]);
    Test.assert(!page.tick());
    Test.assertEqual(v.mode, MODE_REST);
    v.endMs = v.countStartMs;
    Test.assert(page.tick());
    Test.assertEqual(v.mode, MODE_STEP);
    Test.assertEqual(v.w.step()["x"], "A.developpe-couche-halteres");
    return true;
}
