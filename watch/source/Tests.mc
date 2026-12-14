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
    gSend = null;
    gSync = null;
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
    Test.assert(Store.isProgressed(key));
    Test.assertEqual(Store.getHint(key), "+2 kg, repars a 6 reps");
    // Next session: new load, reps pre-filled at the bottom of the range.
    var next = new Workout("A");
    Test.assertEqual(next.weightOf(key), 30.0);
    Test.assertEqual(next.defaultReps(workingStep(next, key, 1)), 6);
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
    Test.assert(!Store.isProgressed(key));
    Test.assert(Store.getHint(key) == null);
    var next = new Workout("A");
    Test.assertEqual(next.defaultReps(workingStep(next, key, 3)), 7);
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
    Test.assert(!Store.isProgressed(key));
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
            Test.assertEqual(v.rampLoad(st), st["i"] == 1 ? "Poids du corps" : "+5 kg");
        }
    }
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
    Test.assertEqual((plank.ex["C.planche~gainage-lateral"] as Dictionary)["hold"], 30);
    Test.assert(!(plank.ex["C.planche~gainage-lateral"] as Dictionary).hasKey("lo"));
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
    var next = w.peek() as Dictionary;
    Test.assertEqual(next["t"], "s");   // the first Bulgarian set, not the skipped ramp-up
    Test.assertEqual(next["x"], "B.squat-bulgare");
    Test.assert(w.advance());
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
    Test.assert(Store.isProgressed(key));
    // The alternative progresses on its own key.
    Test.assertEqual(Store.getWeight(alt, 0.0), 125.0);
    Test.assert(Store.isProgressed(alt));
    return true;
}

(:test)
function testPartialSwapLeavesPlannedExerciseAlone(logger as Test.Logger) as Boolean {
    setUpStore();
    var key = "A.squat";
    var alt = "A.squat~presse-a-cuisses";
    Store.setWeight(key, 100.0);
    Store.setLast(key, [7, 7, 7] as Array<Number>);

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
    Test.assertEqual(lines.size(), 4);
    Test.assertEqual(lines[0][1], "B2 Superset 3 tours");
    Test.assertEqual(lines[1][1], "Squat bulgare 24\u00A0kg/main");
    Test.assertEqual(lines[2][1], "Montee 12\u00A0kg/main\u00A0x5");   // 50% of 24
    Test.assertEqual(lines[3][1], "Lat pulldown 55\u00A0kg");
    Test.assertEqual(lines[2][0], Graphics.COLOR_GREEN);
    // A load not set yet shows in yellow as on the intro.
    w.setWeight("B.lat-pulldown", 0.0);
    Test.assertEqual(v.previewLines(v.introAfterRest())[3][0], Graphics.COLOR_YELLOW);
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

// A swap during the C3 rest lengthens the list; the +/- 15 s hint then gives its space to the list.
(:test)
function testRestFooterIsDroppedOnlyWhenTheListDoesNotFit(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = new Workout("C");
    w.setWeight("C.hip-thrust", 80.0);
    w.setWeight("C.developpe-epaules-halteres-assis", 16.0);
    w.setWeight("C.mollets-assis", 30.0);
    var v = restBeforeBlock(w, "C3");
    var dc = (Graphics.createBufferedBitmap({:width => 454, :height => 454}).get() as Graphics.BufferedBitmap).getDc();
    Test.assert(v.restFooterFits(dc, v.introAfterRest()));   // the planned C3, the fullest block

    v.swap("C.hip-thrust", "C.hip-thrust~hip-thrust-machine");   // no saved load: "poids ?" and a longer ramp line
    var ramp = v.previewLines(v.introAfterRest())[2];
    Test.assertEqual(ramp[1], "Montee 50%\u00A0x8");   // load not set: no "de ta charge", which wraps
    Test.assert(!v.restFooterFits(dc, v.introAfterRest()));
    return true;
}
