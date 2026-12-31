import Toybox.System;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

// Unit tests (mise run test:watch). Compiled only into the --unit-test build.

(:testhelper)
function setUpStore() as Void {
    Application.Storage.clearValues();
    gConfigOverride = null;
    gBuiltInOverride = null;
    gSend = null;
    gSync = null;
    gAppWorkouts = null;
    gExit = null;
    gRunFocus = null;
    gInSession = false;
    gBetaOverride = null;
}

(:testhelper)
function logReps(w as Workout, key as String, reps as Array<Number>) as Void {
    for (var i = 0; i < reps.size(); i++) {
        w.logged.add({"k" => key, "r" => reps[i], "rd" => i + 1, "w" => w.weightOf(key)});
    }
}

(:testhelper)
function workingStep(w as Workout, key as String, round as Number) as Dictionary {
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if ((st["t"] as String).equals("s") && (st["x"] as String).equals(key) && st["rd"] == round) {
            return st;
        }
    }
    throw new Lang.Exception();
}

(:test)
function testKgFormat(logger as Test.Logger) as Boolean {
    Test.assertEqual(Fmt.kg(60.0), "60");
    Test.assertEqual(Fmt.kg(62.5), "62.5");
    Test.assertEqual(Fmt.mmss(125), "2:05");
    return true;
}

(:test)
function testSessionShape(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    Test.assertEqual(w.steps.size(), 49);
    Test.assertEqual(w.step()["b"], "W");
    Test.assert(w.skipBlock());
    Test.assertEqual(w.step()["b"], "A1");
    Test.assertEqual(w.step()["t"], "i");
    Test.assertEqual(w.step()["ss"], 1);
    // Start loads from loads.json: weighted pull-ups +7.5 kg (owner reported about +9 x 6, 2.5 kg grid), dumbbell bench 30 per hand.
    Test.assertEqual(w.weightOf("A.tractions-lestees"), 7.5);
    Test.assertEqual(w.weightOf("A.developpe-couche-halteres"), 30.0);
    Test.assert(w.weightOf("C.tractions-poids-du-corps") == null);
    return true;
}

(:test)
function testAllTopRepsAddsLoad(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.developpe-couche-halteres";
    var w = new Workout("A");
    w.setWeight(key, 28.0);
    logReps(w, key, [8, 8, 8]);
    w.applyProgression();
    Test.assertEqual(Store.getWeight(key, 0.0), 30.0);
    Test.assert(Store.valuesOf(key)["p"] == true);
    Test.assertEqual(Store.getHint(key), "+2 kg, repars a 6 reps");
    // Next session: new load, and no rep count offered at it, as none were ever done there.
    var next = new Workout("A");
    Test.assertEqual(next.weightOf(key), 30.0);
    Test.assert(next.lastReps(workingStep(next, key, 1)) == null);
    return true;
}

(:test)
function testMissedRepKeepsLoad(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.developpe-couche-halteres";
    var w = new Workout("A");
    w.setWeight(key, 28.0);
    logReps(w, key, [8, 8, 7]);
    w.applyProgression();
    Test.assertEqual(Store.getWeight(key, 0.0), 28.0);
    Test.assert(Store.valuesOf(key)["p"] != true);
    Test.assert(Store.getHint(key) == null);
    var next = new Workout("A");
    Test.assertEqual(next.lastReps(workingStep(next, key, 3)), 7);
    return true;
}

(:test)
function testSkippedSetBlocksProgression(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.developpe-couche-halteres";
    var w = new Workout("A");
    w.setWeight(key, 28.0);
    logReps(w, key, [8, 8]);
    w.applyProgression();
    Test.assertEqual(Store.getWeight(key, 0.0), 28.0);
    return true;
}

(:test)
function testBodyweightTopGivesHintOnly(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "C.tractions-poids-du-corps";
    var w = new Workout("C");
    logReps(w, key, [12, 12, 12]);
    w.applyProgression();
    Test.assertEqual(Store.getHint(key), "Top atteint : rends-le plus dur");
    Test.assert(Store.valuesOf(key)["p"] != true);
    return true;
}

(:test)
function testRotation(logger as Test.Logger) as Boolean {
    setUpStore();
    Test.assertEqual(Store.nextSession(), "A");
    Store.advanceRotation("A");
    Test.assertEqual(Store.nextSession(), "B");
    Store.advanceRotation("S1");
    Test.assertEqual(Store.nextSession(), "B");
    Store.advanceRotation("C");
    Test.assertEqual(Store.nextSession(), "A");
    return true;
}

(:test)
function testFinishSavesHistoryAndRotates(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    logReps(w, "B.romanian-deadlift", [10, 9, 8]);
    w.finish(true);
    Test.assertEqual(Store.historyCount(), 1);
    Test.assertEqual(Store.nextSession(), "C");
    var discarded = new Workout("C");
    discarded.finish(false);
    Test.assertEqual(Store.historyCount(), 1);
    Test.assertEqual(Store.nextSession(), "C");
    return true;
}

(:test)
function testRampRoundsDownToStep(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    w.setWeight("A.developpe-couche-halteres", 30.0);
    w.setWeight("A.tractions-lestees", 10.0);
    var v = new WorkoutView(w);
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if ((st["t"] as String).equals("r") && (st["x"] as String).equals("A.developpe-couche-halteres") && st["i"] == 3) {
            Test.assertEqual(v.rampLoad(st), "24 kg/main");   // 85% of 30 = 25.5 -> 24 (2 kg step)
        }
        if ((st["t"] as String).equals("r") && (st["x"] as String).equals("A.squat") && st["i"] == 1) {
            Test.assertEqual(v.rampLoad(st), "50% de ta charge");   // working load not set yet
        }
        if ((st["t"] as String).equals("r") && (st["x"] as String).equals("A.tractions-lestees")) {
            // The owner asked for "lest 0" instead of "poids du corps" on a weighted exercise.
            Test.assertEqual(v.rampLoad(st), st["i"] == 1 ? "Lest 0" : "+5 kg");
        }
    }
    return true;
}

// A session saved the way the watch saves one: working weight set, sets logged, then finish(true).
(:testhelper)
function saveSession(id as String, key as String, kg as Float, reps as Array<Number>) as Void {
    var w = new Workout(id);
    w.setWeight(key, kg);
    logReps(w, key, reps);
    w.finish(true);
}

// The view on warm-up set `i` of `key`, as the watch shows it.
(:testhelper)
function onRamp(w as Workout, key as String, i as Number) as WorkoutView {
    for (var k = 0; k < w.steps.size(); k++) {
        var st = w.steps[k];
        if ((st["t"] as String).equals("r") && (st["x"] as String).equals(key) && st["i"] == i) {
            w.idx = k;
            return new WorkoutView(w);
        }
    }
    throw new Lang.Exception();
}

(:testhelper)
function row(items as Array, i as Number) as String {
    return (items[i] as Array)[2] as String;
}

// The owner asked for "lest 0" instead of "poids du corps" on weighted pull-ups and dips;
// an exercise that is never weighted keeps "poids du corps".
(:test)
function testZeroAddedLoadReadsLestZero(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    w.setWeight("A.tractions-lestees", 0.0);
    var v = new WorkoutView(w);
    Test.assertEqual(v.loadText("A.tractions-lestees"), "Lest 0");
    var c = new WorkoutView(new Workout("C"));
    Test.assertEqual(c.loadText("C.tractions-poids-du-corps"), "poids du corps");
    return true;
}

// The owner's ask: the warm-up says it is 50% of the weight used last time, and what that comes to.
(:test)
function testWarmUpShowsItsShareOfLastTimesWeight(logger as Test.Logger) as Boolean {
    setUpStore();
    saveSession("A", "A.squat", 80.0, [7, 7, 7] as Array<Number>);   // under the top of 6-8: no raise
    var w = new Workout("A");
    var v = onRamp(w, "A.squat", 1);
    var items = v.rampItems(w.step());
    Test.assertEqual(items.size(), 5);
    Test.assertEqual(row(items, 2), "40 kg x6");
    Test.assertEqual(row(items, 3), "50% de 80 kg");
    Test.assertEqual(row(items, 4), "Derniere fois 80 kg");
    // Remembered, so the warm-up asks for no weight: UP changes nothing.
    Test.assert(v.weightedKey() == null);
    v.adjust(1);
    Test.assertEqual(w.weightOf("A.squat"), 80.0);
    return true;
}

// The owner's ask: weights against last time's, so a raise from double progression shows on the warm-up.
(:test)
function testWarmUpAfterARaiseShowsTodaysBaseAndLastTime(logger as Test.Logger) as Boolean {
    setUpStore();
    saveSession("A", "A.squat", 80.0, [8, 8, 8] as Array<Number>);   // every set at the top: +5 kg
    var w = new Workout("A");
    var v = onRamp(w, "A.squat", 1);
    var items = v.rampItems(w.step());
    Test.assertEqual(row(items, 2), "40 kg x6");   // 50% of 85 = 42.5, down to the 5 kg step
    Test.assertEqual(row(items, 3), "50% de 85 kg");
    Test.assertEqual(row(items, 4), "Derniere fois 80 kg");
    return true;
}

// Nothing to remember yet (start 0 = calibrate): the warm-up still takes the working weight with +/-.
(:test)
function testFirstWarmUpStillSetsTheWorkingWeight(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var v = onRamp(w, "A.squat", 1);
    var items = v.rampItems(w.step());
    Test.assertEqual(items.size(), 4);
    Test.assertEqual(row(items, 2), "50% de ta charge x6");
    Test.assertEqual(row(items, 3), "Travail : poids ?");
    Test.assertEqual((items[3] as Array)[1], Graphics.COLOR_YELLOW);
    Test.assertEqual(v.weightedKey(), "A.squat");
    v.adjust(1);
    v.adjust(1);
    Test.assertEqual(w.weightOf("A.squat"), 10.0);
    Test.assertEqual(row(v.rampItems(w.step()), 2), "5 kg x6");
    return true;
}

// Sessions saved before last weights were stored: the history already on the watch gives them.
(:test)
function testLastWeightsComeFromHistorySavedBefore(logger as Test.Logger) as Boolean {
    setUpStore();
    var bench = "A.developpe-couche-halteres";
    var barbell = "A.developpe-couche-halteres~developpe-couche-barre";
    // Records as the previous version saved them, oldest first.
    Store.appendHistory({"id" => "A", "start" => 1796500000, "dur" => 2900, "sets" => [
        {"k" => "A.squat", "r" => 8, "rd" => 1, "w" => 75.0},
        {"k" => bench, "r" => 7, "rd" => 1, "w" => 28.0}
    ]});
    Store.appendHistory({"id" => "A", "start" => 1797100000, "dur" => 3000, "sets" => [
        {"k" => "A.squat", "r" => 7, "rd" => 1, "w" => 80.0},
        {"k" => bench, "r" => 6, "rd" => 1, "w" => 30.0},     // round 1 on dumbbells,
        {"k" => barbell, "r" => 8, "rd" => 2, "w" => 60.0}    // then swapped for the barbell
    ]});
    var w = new Workout("A");
    Test.assertEqual(w.lastWeightOf("A.squat"), 80.0);   // the newest session wins
    Test.assertEqual(w.lastWeightOf(bench), 28.0);       // partly swapped: the session before, as for its last reps
    Test.assertEqual(w.lastWeightOf(barbell), 60.0);
    Test.assert(w.lastWeightOf("A.rowing-buste-supporte") == null);
    return true;
}

(:testhelper)
function goToStep(w as Workout, key as String, round as Number) as Void {
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if ((st["t"] as String).equals("s") && (st["x"] as String).equals(key) && st["rd"] == round) {
            w.idx = i;
            return;
        }
    }
    throw new Lang.Exception();
}

(:test)
function testAlternativesListed(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var alts = w.alternativesOf("A.squat");
    Test.assertEqual(alts.size(), 3);
    Test.assertEqual(alts[0], "A.squat~presse-a-cuisses");   // program order, not hash order
    Test.assertEqual(alts[1], "A.squat~hack-squat-machine");
    Test.assertEqual(alts[2], "A.squat~squat-gobelet-halteres");
    // Shared fields are filled in from the planned exercise.
    var hack = w.ex["A.squat~hack-squat-machine"] as Dictionary;
    Test.assertEqual(hack["sets"], 3);
    Test.assertEqual(hack["lo"], 6);
    Test.assertEqual(hack["hi"], 8);
    Test.assertEqual(hack["rir"], 1);
    var press = w.ex["A.squat~presse-a-cuisses"] as Dictionary;
    Test.assertEqual(press["lo"], 8);   // its own range wins
    var plank = new Workout("C");
    Test.assertEqual((plank.ex["C.gainage-lateral~planche"] as Dictionary)["hold"], 45);
    Test.assert(!(plank.ex["C.gainage-lateral~planche"] as Dictionary).hasKey("lo"));
    Test.assertEqual(w.originOf("A.squat~presse-a-cuisses"), "A.squat");
    Test.assertEqual((w.ex["A.squat~presse-a-cuisses"] as Dictionary)["n"], "Presse a cuisses");
    // From an alternative: the planned exercise comes first, the current one is left out.
    var back = w.alternativesOf("A.squat~presse-a-cuisses");
    Test.assertEqual(back.size(), 3);
    Test.assertEqual(back[0], "A.squat");
    Test.assertEqual(back[1], "A.squat~hack-squat-machine");
    return true;
}

(:test)
function testSwapRewritesRestOfBlockOnly(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var alt = "A.squat~hack-squat-machine";
    goToStep(w, "A.squat", 2);
    w.swapExercise("A.squat", alt, w.idx);
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if (!st.hasKey("x") || !(st["b"] as String).equals("A2")) {
            continue;
        }
        var k = st["x"] as String;
        if (k.equals("A.rowing-buste-supporte")) {
            continue;
        }
        var done = (st["t"] as String).equals("s") && st["rd"] == 1;
        var ramp = (st["t"] as String).equals("r");   // ramp-ups come before round 1: already done
        Test.assertEqual(k, (done || ramp) ? "A.squat" : alt);
    }
    // The superset partner is untouched.
    Test.assertEqual(w.weightOf("A.rowing-buste-supporte"), 0.0);
    Test.assert(w.weightOf(alt) != null);
    return true;
}

(:test)
function testSwapAtIntroRewritesBlockList(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var alt = "A.developpe-couche-halteres~developpe-couche-barre";
    while (!((w.step()["t"] as String).equals("i") && (w.step()["b"] as String).equals("A1"))) {
        w.advance();
    }
    var v = new WorkoutView(w);
    Test.assertEqual(v.swappable().size(), 2);   // both exercises of the superset
    w.swapExercise("A.developpe-couche-halteres", alt, w.idx);
    var xs = w.step()["xs"] as Array<String>;
    Test.assertEqual(xs[0], "A.tractions-lestees");
    Test.assertEqual(xs[1], alt);
    // Ramp-ups and working sets of that exercise now carry the alternative.
    var found = 0;
    for (var i = w.idx; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if ((st["b"] as String).equals("A1") && st.hasKey("x")) {
            Test.assert(!(st["x"] as String).equals("A.developpe-couche-halteres"));
            found += (st["x"] as String).equals(alt) ? 1 : 0;
        }
    }
    Test.assertEqual(found, 3 + 3);   // 3 ramp-ups + 3 rounds
    return true;
}

(:test)
function testSwapToBodyweightSkipsRamps(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    while (!((w.step()["t"] as String).equals("i") && (w.step()["b"] as String).equals("B2"))) {
        w.advance();
    }
    var pulldown = "B.lat-pulldown";
    var bodyweight = "B.lat-pulldown~tractions-prise-neutre";
    var weighted = "B.lat-pulldown~tirage-vertical-machine-convergente";
    var intro = w.idx;
    var ramp = intro + 2;   // B2 leads with the Bulgarian: its ramp-up is intro + 1, the pulldown's follows

    // Weighted alternative: the ramp-up (60% of the working load) stays.
    w.swapExercise(pulldown, weighted, w.idx);
    Test.assert(w.weightOf(weighted) != null);
    Test.assert(!w.steps[ramp].hasKey("sk"));
    Test.assertEqual(w.steps[ramp]["x"], weighted);

    // Bodyweight alternative: that ramp-up is skipped, advance() jumps over it.
    w.swapExercise(weighted, bodyweight, w.idx);
    Test.assert(w.weightOf(bodyweight) == null);
    Test.assertEqual(w.steps[ramp]["sk"], 1);
    w.idx = intro + 1;   // the Bulgarian's ramp-up
    Test.assert(w.advance());
    var next = w.step();
    Test.assertEqual(next["t"], "s");   // the first Bulgarian set, not the skipped ramp-up
    Test.assertEqual(next["x"], "B.squat-bulgare");
    Test.assertEqual(w.idx, intro + 3);

    // Back to the planned exercise from before the ramp: it is there again.
    w.idx = intro;
    w.swapExercise(bodyweight, pulldown, w.idx);
    Test.assert(!w.steps[ramp].hasKey("sk"));
    Test.assertEqual(w.steps[ramp]["x"], pulldown);
    return true;
}

(:test)
function testBulgarianPausesThirtySecondsBetweenLegsThenLogsReps(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    while (!((w.step()["t"] as String).equals("s") && (w.step()["x"] as String).equals("B.squat-bulgare"))) {
        w.advance();
    }
    var v = new WorkoutView(w);
    var idx = w.idx;

    // Leg one done: a counted 30 s rest on the same set, not the reps log and not the next step.
    v.select();
    Test.assertEqual(v.mode, MODE_REST);
    Test.assertEqual(v.totalS, 30);
    Test.assertEqual(w.idx, idx);

    // Pressing during the rest skips it: back to the same set for leg two.
    v.select();
    Test.assertEqual(v.mode, MODE_STEP);
    Test.assertEqual(w.idx, idx);
    Test.assert(v.legTwo);

    // Leg two done: the reps log, as for any set.
    v.select();
    Test.assertEqual(v.mode, MODE_LOG);

    // The countdown running out does the same as pressing.
    v.mode = MODE_STEP;
    v.legTwo = false;
    v.select();
    v.endMs = System.getTimer() - 1;
    v.onTick();
    Test.assertEqual(v.mode, MODE_STEP);
    Test.assertEqual(w.idx, idx);
    Test.assert(v.legTwo);

    // The next Bulgarian set pauses again; a swapped-in alternative (own entry, no side rest) goes straight to the log.
    v.nextStep();
    Test.assert(!v.legTwo);
    w.swapExercise("B.squat-bulgare", "B.squat-bulgare~fentes-marchees-halteres", w.idx);
    while (!((w.step()["t"] as String).equals("s") && (w.step()["x"] as String).equals("B.squat-bulgare~fentes-marchees-halteres"))) {
        w.advance();
    }
    v.mode = MODE_STEP;
    v.select();
    Test.assertEqual(v.mode, MODE_LOG);
    return true;
}

// Overlap audit, 2026-12-26: the planned C4 side hold (Gainage lateral, 30 s a side) must time both sides.
(:test)
function testPerSideHoldTimesBothSides(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("C");
    while (!((w.step()["t"] as String).equals("s") && (w.step()["x"] as String).equals("C.gainage-lateral"))) {
        w.advance();
    }
    var v = new WorkoutView(w);
    var idx = w.idx;

    // Side one: a 30 s countdown that ends on the same set, not in a rest and not in the log.
    v.select();
    Test.assertEqual(v.mode, MODE_TIMER);
    Test.assertEqual(v.totalS, 30);
    v.select();
    Test.assertEqual(v.mode, MODE_STEP);
    Test.assertEqual(w.idx, idx);
    Test.assert(v.legTwo);

    // Side two: another 30 s countdown, then the rest of the set.
    v.select();
    Test.assertEqual(v.mode, MODE_TIMER);
    Test.assertEqual(v.totalS, 30);
    v.select();
    Test.assertEqual(v.mode, MODE_REST);
    v.nextStep();
    Test.assert(!v.legTwo);

    // An alternative that is not per side (the plank) times one hold only.
    w.swapExercise("C.gainage-lateral", "C.gainage-lateral~planche", idx);
    v.nextStep();
    while (!((w.step()["t"] as String).equals("s") && (w.step()["x"] as String).equals("C.gainage-lateral~planche"))) {
        w.advance();
    }
    v.mode = MODE_STEP;
    v.select();
    Test.assertEqual(v.totalS, 45);
    v.select();
    Test.assertEqual(v.mode, MODE_REST);
    return true;
}

(:test)
function testSwapDoesNotTouchPlannedProgression(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.squat";
    var alt = "A.squat~hack-squat-machine";
    Store.setWeight(key, 100.0);
    Store.setLast(key, [8, 8, 8] as Array<Number>);
    Store.setOutcome(key, "+2.5 kg, repars a 6 reps", true);

    var w = new Workout("A");
    goToStep(w, key, 1);
    w.swapExercise(key, alt, w.idx);
    w.setWeight(alt, 120.0);
    logReps(w, alt, [8, 8, 8]);   // all sets at the top of the range on the alternative
    w.applyProgression();

    // The planned squat keeps its load, last reps and hint exactly as before.
    Test.assertEqual(Store.getWeight(key, 0.0), 100.0);
    Test.assertEqual((Store.getLast(key) as Array<Number>).size(), 3);
    Test.assertEqual((Store.getLast(key) as Array<Number>)[0], 8);
    Test.assertEqual(Store.getHint(key), "+2.5 kg, repars a 6 reps");
    Test.assert(Store.valuesOf(key)["p"] == true);
    // The alternative progresses on its own key.
    Test.assertEqual(Store.getWeight(alt, 0.0), 125.0);
    Test.assert(Store.valuesOf(alt)["p"] == true);
    return true;
}

(:test)
function testPartialSwapLeavesPlannedExerciseAlone(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.squat";
    var alt = "A.squat~presse-a-cuisses";
    Store.setWeight(key, 100.0);
    Store.setLast(key, [7, 7, 7] as Array<Number>);
    Store.setLastWeight(key, 95.0);   // last session at 95 kg, raised to 100 since

    var w = new Workout("A");
    logReps(w, key, [6]);            // round 1 done on the planned exercise
    goToStep(w, key, 2);
    w.swapExercise(key, alt, w.idx);        // machine taken from round 2
    w.logged.add({"k" => alt, "r" => 10, "rd" => 2, "w" => 0.0});
    w.logged.add({"k" => alt, "r" => 10, "rd" => 3, "w" => 0.0});
    w.applyProgression();

    Test.assertEqual(Store.getWeight(key, 0.0), 100.0);
    Test.assertEqual((Store.getLast(key) as Array<Number>)[0], 7);   // not overwritten by the partial 6
    Test.assertEqual((Store.getLast(key) as Array<Number>).size(), 3);
    Test.assertEqual((Store.getLast(alt) as Array<Number>).size(), 2);
    Test.assertEqual(Store.getLastWeight(key), 95.0);   // nor its last weight by the partial 100 kg
    Test.assertEqual(Store.getLastWeight(alt), 0.0);
    return true;
}

(:test)
function testSwapAwayAndBackKeepsPlannedProgression(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.squat";
    var alt = "A.squat~hack-squat-machine";
    Store.setWeight(key, 100.0);
    var w = new Workout("A");
    goToStep(w, key, 1);
    w.swapExercise(key, alt, w.idx);
    w.swapExercise(alt, key, w.idx);   // machine free again before any set
    logReps(w, key, [8, 8, 8]);
    w.applyProgression();
    Test.assertEqual(Store.getWeight(key, 0.0), 105.0);   // squat steps 5 kg
    Test.assertEqual((Store.getLast(key) as Array<Number>).size(), 3);
    return true;
}

(:test)
function testSwapBackAndHistoryRecord(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.squat";
    var alt = "A.squat~hack-squat-machine";
    var w = new Workout("A");
    goToStep(w, key, 1);
    w.swapExercise(key, alt, w.idx);
    w.swapExercise(alt, key, w.idx);   // machine free again
    Test.assertEqual(w.step()["x"], key);
    w.swapExercise(key, alt, w.idx);
    goToStep(w, alt, 2);
    w.logSet(8);                 // logs under the alternative key
    w.finish(true);
    Test.assertEqual(Store.historyCount(), 1);
    var rec = Application.Storage.getValue("hist.0") as Dictionary;
    var sets = rec["sets"] as Array<Dictionary>;
    Test.assertEqual(sets.size(), 1);
    Test.assertEqual(sets[0]["k"], alt);          // the existing "k" field carries the swap
    Test.assertEqual(sets[0]["rd"], 2);
    Test.assertEqual(sets[0].size(), 4);          // k, r, rd, w: same record shape as before
    return true;
}

(:test)
function testDumbbellLoadsAreLabelledPerHand(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var lat = "A.elevations-laterales-halteres";
    Test.assert(w.isPerHand(lat));
    Test.assert(!w.isPerHand("A.squat"));
    Test.assertEqual(w.weightLabel(lat, 6.0), "6 kg/main");
    Test.assertEqual(w.weightLabel("A.squat", 60.0), "60 kg");
    return true;
}

// The rest before a new block previews it; leaving the rest lands on its first shown step.
(:testhelper)
function restBeforeBlock(w as Workout, block as String) as WorkoutView {
    var i = 0;
    while (!((w.steps[i]["t"] as String).equals("i") && (w.steps[i]["b"] as String).equals(block))) {
        i += 1;
    }
    w.idx = i - 1;
    var v = new WorkoutView(w);
    v.startCountdown(120, MODE_REST);
    return v;
}

(:test)
function testRestBeforeBlockListsLoadsAndFirstWarmUp(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    w.setWeight("B.squat-bulgare", 24.0);
    w.setWeight("B.lat-pulldown", 55.0);
    var v = restBeforeBlock(w, "B2");
    var lines = v.previewLines(v.introAfterRest());
    Test.assertEqual(lines.size(), 5);
    Test.assertEqual(lines[0][1], "Superset fini");
    Test.assertEqual(lines[1][1], "B2 Superset 3 tours");
    Test.assertEqual(lines[2][1], "Squat bulgare 24\u00A0kg/main");
    Test.assertEqual(lines[3][1], "Montee 12\u00A0kg/main\u00A0x5");   // 50% of 24
    Test.assertEqual(lines[4][1], "Lat pulldown 55\u00A0kg");
    Test.assertEqual(lines[3][0], Graphics.COLOR_GREEN);
    // A load not set yet shows in yellow as on the intro.
    w.setWeight("B.lat-pulldown", 0.0);
    Test.assertEqual(v.previewLines(v.introAfterRest())[4][0], Graphics.COLOR_YELLOW);
    return true;
}

(:test)
function testRestEndLandsOnFirstWarmUpNotIntro(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    var v = restBeforeBlock(w, "B2");
    var intro = v.introAfterRest();
    v.select();   // START during the rest
    Test.assertEqual(v.mode, MODE_STEP);
    Test.assertEqual(w.idx, intro + 1);
    Test.assertEqual(w.step()["t"], "r");
    Test.assertEqual(w.step()["x"], "B.squat-bulgare");

    v = restBeforeBlock(w, "B2");   // the countdown running out
    v.endMs = System.getTimer() - 1;
    v.onTick();
    Test.assertEqual(w.idx, intro + 1);

    v = restBeforeBlock(w, "B2");   // Passer l'etape
    v.skipStep();
    Test.assertEqual(w.idx, intro + 1);
    return true;
}

(:test)
function testFirstBlockAfterWarmUpKeepsItsIntro(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    var i = 0;
    while (!(w.steps[i]["t"] as String).equals("i")) {
        i += 1;
    }
    w.idx = i - 1;
    Test.assertEqual(w.step()["t"], "w");
    var v = new WorkoutView(w);
    v.startCountdown(30, MODE_REST);
    Test.assertEqual(v.introAfterRest(), i);   // the rest still previews it
    v.select();
    Test.assertEqual(w.idx, i);
    Test.assertEqual(w.step()["t"], "i");
    return true;
}

(:test)
function testSwapAndSkipBlockDuringRestActOnNextBlock(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("B");
    var v = restBeforeBlock(w, "B2");
    var intro = v.introAfterRest();
    var before = w.idx;
    var xs = v.swappable();
    Test.assertEqual(xs.size() > 0, true);
    var from = "B.squat-bulgare";
    var alt = "B.squat-bulgare~fentes-marchees-halteres";
    v.swap(from, alt);
    Test.assertEqual(v.mode, MODE_REST);   // the rest keeps running
    Test.assertEqual(w.idx, before);
    Test.assertEqual((w.steps[intro]["xs"] as Array<String>)[0], alt);
    var swapped = 0;
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if (st.hasKey("x") && (st["b"] as String).equals("B2")) {
            Test.assert(!(st["x"] as String).equals(from));   // no step of the block keeps the planned exercise
            swapped += (st["x"] as String).equals(alt) ? 1 : 0;
        }
    }
    Test.assertEqual(swapped, 1 + 3);   // its ramp-up and three working sets
    v.select();
    Test.assertEqual(w.step()["x"], alt);   // lands on the swapped exercise's first step

    // Passer le bloc during a rest skips the block shown, not the one just finished.
    w = new Workout("B");
    v = restBeforeBlock(w, "B2");
    v.skipBlock();
    Test.assertEqual(w.step()["b"], "B3");
    Test.assertEqual(w.step()["t"], "i");
    return true;
}

// The approved order when a rest's list outgrows the screen: the +/- 15 s hint gives its space first, then
// "Superset fini". The rest before C3 is the fullest block.
(:test)
function testRestGivesUpTheHintThenTheBlockEndLine(logger as Test.Logger) as Boolean {
    setUpStore();
    var dc = (Graphics.createBufferedBitmap({:width => 454, :height => 454}).get() as Graphics.BufferedBitmap).getDc();
    var w = new Workout("C");
    var v = restBeforeBlock(w, "C1");
    Test.assert(v.fitsAboveHint(dc, v.shownPreviewItems(dc, v.introAfterRest())));

    w.setWeight("C.leg-curl-assis", 80.0);
    w.setWeight("C.developpe-epaules-halteres-assis", 16.0);
    w.setWeight("C.mollets-assis", 30.0);
    v = restBeforeBlock(w, "C3");
    Test.assert(!v.fitsAboveHint(dc, v.shownPreviewItems(dc, v.introAfterRest())));
    Test.assertEqual(row(v.shownPreviewItems(dc, v.introAfterRest()), 1), "Superset fini");

    v.swap("C.leg-curl-assis", "C.leg-curl-assis~leg-curl-allonge-machine");   // no saved load: "poids ?" and a longer name
    Test.assertEqual(row(v.shownPreviewItems(dc, v.introAfterRest()), 1), "C3 Superset 3 tours");
    return true;
}

// Index of `key`'s working set of round `round`.
(:testhelper)
function workingIndex(w as Workout, key as String, round as Number) as Number {
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if ((st["t"] as String).equals("s") && (st["x"] as String).equals(key) && st["rd"] == round) {
            return i;
        }
    }
    throw new Lang.Exception();
}

// The rest that follows step `i`, with nothing logged.
(:testhelper)
function restAfter(w as Workout, i as Number) as WorkoutView {
    w.idx = i;
    var v = new WorkoutView(w);
    v.startCountdown(60, MODE_REST);
    return v;
}

(:testhelper)
function color(items as Array, i as Number) as Number {
    return (items[i] as Array)[1] as Number;
}

// The owner's asks: a rest names the load to put on the bar, never a share of it ("squat 50% de ta charge"),
// and the reps to do, so that the set can start at 0:00 without reading the next screen.
// Without a working weight (start 0 = calibrate) there is no load to name, so the rest says "poids ?" in yellow.
(:test)
function testRestNamesTheLoadToPutOnNeverAShare(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var v = restBeforeBlock(w, "A2");
    var lines = v.previewLines(v.introAfterRest());
    Test.assertEqual(lines[2][1], "Squat poids\u00A0?");
    Test.assertEqual(lines[3][1], "Montee x6,\u00A0poids\u00A0?");
    Test.assertEqual(lines[3][0], Graphics.COLOR_YELLOW);

    v = restAfter(w, onRamp(w, "A.squat", 1).w.idx);   // between the first two squat warm-ups
    Test.assertEqual(row(v.restItems(), 3), "Squat x3,\u00A0poids\u00A0?");
    Test.assertEqual(color(v.restItems(), 3), Graphics.COLOR_YELLOW);
    v = restAfter(w, workingIndex(w, "A.squat", 1));   // before the first rowing set
    Test.assertEqual(row(v.restItems(), 3), "Rowing buste supporte x8-12,\u00A0poids\u00A0?");

    // Once the working weights are set, the same rests name kilograms.
    w.setWeight("A.squat", 80.0);
    w.setWeight("A.rowing-buste-supporte", 50.0);
    Test.assertEqual(row(v.restItems(), 3), "Rowing buste supporte 50\u00A0kg\u00A0x8-12");
    Test.assertEqual(color(v.restItems(), 3), Graphics.COLOR_WHITE);
    v = restAfter(w, onRamp(w, "A.squat", 1).w.idx);
    Test.assertEqual(row(v.restItems(), 3), "Squat 55\u00A0kg\u00A0x3");   // 70% of 80 = 56, down to the 5 kg step
    v = restBeforeBlock(w, "A2");
    lines = v.previewLines(v.introAfterRest());
    Test.assertEqual(lines[3][1], "Montee 40\u00A0kg\u00A0x6");
    Test.assertEqual(lines[3][0], Graphics.COLOR_GREEN);
    return true;
}

// The owner's ask: see when a set is its exercise's last, to give everything on it and to unload the bar or
// free the machine after it. In a superset the last round is the last set of each exercise.
(:test)
function testLastSetOfAnExerciseIsMarked(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var v = new WorkoutView(w);
    w.idx = workingIndex(w, "A.squat", 2);
    Test.assertEqual(v.setTitle(w.step())[1], "A2a Superset tour 2/3");
    Test.assertEqual(v.setTitle(w.step())[0], Graphics.COLOR_ORANGE);
    w.idx = workingIndex(w, "A.squat", 3);
    Test.assertEqual(v.setTitle(w.step())[1], "A2a Derniere serie");
    Test.assertEqual(v.setTitle(w.step())[0], Graphics.COLOR_RED);
    w.idx = workingIndex(w, "A.rowing-buste-supporte", 3);
    Test.assertEqual(v.setTitle(w.step())[1], "A2b Derniere serie");

    v = restAfter(w, workingIndex(w, "A.rowing-buste-supporte", 2));   // the third squat set comes next
    Test.assertEqual(row(v.restItems(), 2), "Superset, reste 2 series");   // the last round is red
    Test.assertEqual(color(v.restItems(), 2), Graphics.COLOR_RED);
    v = restAfter(w, workingIndex(w, "A.squat", 3));
    Test.assertEqual(row(v.restItems(), 2), "Superset, derniere serie");
    Test.assertEqual(color(v.restItems(), 2), Graphics.COLOR_RED);

    var s1 = new Workout("S1");   // a straight block: four sets of one exercise
    var v1 = new WorkoutView(s1);
    s1.idx = workingIndex(s1, "S1.tractions-poitrine-barre", 4);
    Test.assertEqual(v1.setTitle(s1.step())[1], "S1a Derniere serie");
    v1 = restAfter(s1, workingIndex(s1, "S1.tractions-poitrine-barre", 1));
    Test.assertEqual(row(v1.restItems(), 2), "Exercice, reste 3 series");
    Test.assertEqual(color(v1.restItems(), 2), Graphics.COLOR_LT_GRAY);
    v1 = restAfter(s1, workingIndex(s1, "S1.tractions-poitrine-barre", 3));
    Test.assertEqual(row(v1.restItems(), 2), "Derniere serie");
    v1 = restAfter(s1, workingIndex(s1, "S1.tractions-poitrine-barre", 4));
    Test.assertEqual(v1.previewLines(v1.introAfterRest())[0][1], "Exercice fini");
    Test.assertEqual(v1.previewLines(v1.introAfterRest())[0][0], Graphics.COLOR_GREEN);

    // The Bulgarian's pause between legs of its last set: the second leg is still that last set.
    var b = new Workout("B");
    var vb = new WorkoutView(b);
    b.idx = workingIndex(b, "B.squat-bulgare", 3);
    vb.select();
    Test.assert(vb.legPause);
    Test.assertEqual(row(vb.restItems(), 2), "Superset, reste 2 series");   // this set and the last pulldown
    Test.assertEqual(row(vb.restItems(), 3), "Squat bulgare : 2e\u00A0jambe\u00A0x6-8\u00A0/cote");
    return true;
}

// The owner's ask: a rest counts the sets left in the superset, not in the session, to know when to unload, and
// says which superset ends the session. A2 holds 6 working sets, A4 holds 4.
(:test)
function testSetsLeftCountDownWithinTheSuperset(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("A");
    var v = restAfter(w, workingIndex(w, "A.squat", 1));
    Test.assertEqual(row(v.restItems(), 2), "Superset, reste 5 series");
    Test.assertEqual(color(v.restItems(), 2), Graphics.COLOR_LT_GRAY);
    v = restAfter(w, workingIndex(w, "A.squat", 2));
    Test.assertEqual(row(v.restItems(), 2), "Superset, reste 3 series");
    v = restAfter(w, onRamp(w, "A.squat", 1).w.idx);
    Test.assertEqual(row(v.restItems(), 2), "Montee 2/3, reste 6");

    v = restBeforeBlock(w, "A3");   // no warm-up: the first exercise opens the block, so it carries its reps
    var lines = v.previewLines(v.introAfterRest());
    Test.assertEqual(lines.size(), 4);
    Test.assertEqual(lines[0][1], "Superset fini");
    Test.assertEqual(lines[0][0], Graphics.COLOR_GREEN);
    Test.assertEqual(lines[1][1], "A3 Superset 3 tours");
    Test.assertEqual(lines[2][1], "Elevations laterales halteres x12-20,\u00A0poids\u00A0?");
    Test.assertEqual(lines[3][1], "Releves de genoux suspendu poids\u00A0du\u00A0corps");

    v = restBeforeBlock(w, "A4");
    lines = v.previewLines(v.introAfterRest());
    Test.assertEqual(lines[1][1], "Dernier superset, reste 4");
    Test.assertEqual(lines[1][0], Graphics.COLOR_ORANGE);

    v = restAfter(w, workingIndex(w, "A.face-pull", 1));
    Test.assertEqual(row(v.restItems(), 2), "Dernier superset, reste 3");
    Test.assertEqual(color(v.restItems(), 2), Graphics.COLOR_ORANGE);
    v = restAfter(w, workingIndex(w, "A.curl-marteau-halteres", 1));
    Test.assertEqual(row(v.restItems(), 2), "Dernier superset, reste 2");
    Test.assertEqual(color(v.restItems(), 2), Graphics.COLOR_RED);
    v = restAfter(w, workingIndex(w, "A.face-pull", 2));   // the next set ends the session
    Test.assertEqual(row(v.restItems(), 2), "Derniere serie de seance");
    Test.assertEqual(color(v.restItems(), 2), Graphics.COLOR_RED);
    v.select();   // the rest ends on that set
    Test.assertEqual(v.mode, MODE_STEP);
    Test.assertEqual(v.setTitle(w.step())[1], "Derniere serie de seance");
    Test.assertEqual(v.setTitle(w.step())[0], Graphics.COLOR_RED);
    v.select();
    v.adjust(1);   // no reps known yet: UP gives the count
    v.select();   // its reps logged: the session is over
    Test.assertEqual(v.mode, MODE_DONE);

    // Passer le bloc during the rest before A3: the count is A4's own, without A3's skipped sets.
    w = new Workout("A");
    v = restBeforeBlock(w, "A3");
    v.skipBlock();
    v.select();   // A4's intro
    Test.assertEqual(w.step()["x"], "A.face-pull");
    Test.assertEqual(v.setsInBlock(w.idx), 4);
    return true;
}

// Standing rule: every rest shows its countdown, and at its full size (approved: a list too long gives up the
// "+/- 15 s" hint first). On every rest of the author's sessions, with no weight saved and with heavy ones,
// nothing runs past the space the list is drawn in.
(:test)
function testEveryRestStillFits(logger as Test.Logger) as Boolean {
    var dc = (Graphics.createBufferedBitmap({:width => 454, :height => 454}).get() as Graphics.BufferedBitmap).getDc();
    var fh = dc.getFontHeight(Graphics.FONT_XTINY);
    var ids = ["A", "B", "C", "S1", "S2"];
    var dropped = 0;
    for (var n = 0; n < ids.size() * 2; n++) {
        setUpStore();
        var w = new Workout(ids[n / 2]);
        if (n % 2 == 1) {
            var keys = w.ex.keys();
            for (var k = 0; k < keys.size(); k++) {
                var key = keys[k] as String;
                if ((w.ex[key] as Dictionary).hasKey("inc")) {
                    w.setWeight(key, w.isPerHand(key) ? 32.0 : w.isAdded(key) ? 27.5 : 102.5);
                }
            }
        }
        for (var i = 0; i < w.steps.size(); i++) {
            if ((w.steps[i]["rest"] as Number) <= 0 || w.steps[i].hasKey("sk")) {
                continue;
            }
            var v = restAfter(w, i);
            var at = v.introAfterRest();
            var items = at >= 0 ? v.shownPreviewItems(dc, at) : v.restItems();
            if (at < 0 && items.size() > 2) {
                Test.assert(dc.getTextWidthInPixels(row(items, 2), Graphics.FONT_XTINY) <= dc.getWidth() * 3 / 4);
            }
            var above = v.fitsAboveHint(dc, items);
            if (!above) {
                dropped += 1;
                Test.assert(Fmt.fits(dc, items, 22 + fh, dc.getHeight() - 50, 10));
            }
            // The countdown is drawn in the font the rest asks for, except where the list is too long even without
            // the hint and keeps "Superset fini", as the approved screen before C3 shows: there, and before A3
            // once its lateral raise has a load, which takes its line to three.
            var drawn = Fmt.layout(dc, items, above ? 30 + fh : 22 + fh, dc.getHeight() - (above ? 50 + fh : 50));
            var countdown = at >= 0 ? 0 : 1;
            var block = at >= 0 ? w.steps[at]["b"] as String : "";
            if (!block.equals("C3") && !(block.equals("A3") && n % 2 == 1)) {
                Test.assertEqual((drawn[0] as Array<Number>)[countdown], (items[countdown] as Array)[0]);
            }
        }
    }
    // Two kinds of rest give up the hint: a name that takes three lines with its load and reps, and a block
    // preview whose list would otherwise shrink the countdown.
    Test.assertEqual(dropped, 28);
    return true;
}
