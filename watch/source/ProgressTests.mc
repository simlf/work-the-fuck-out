import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

// The push to progress, as the owner approved it: one more rep than last time below the top of the range, then a
// refusable try of the next load after two sessions without progress. Weights and ranges are the author's program:
// dumbbell bench 3x6-8 from 30 kg per hand (2 kg steps), weighted pull-ups 3x5-7 from +7.5 kg (2.5 kg steps).

// A session started `days` ago, so that sessions saved by one test are told apart and can be old.
(:testhelper)
function sessionAgo(id as String, days as Number) as Workout {
    var w = new Workout(id);
    w.startEpoch = Time.now().value() - days * 24 * 3600;
    return w;
}

// Logs the given reps on the working sets, as START on the reps screen does, then saves.
(:testhelper)
function logAndSave(w as Workout, done as Dictionary) as Void {
    for (var i = 0; i < w.steps.size(); i++) {
        var st = w.steps[i];
        if ((st["t"] as String).equals("s") && done.hasKey(st["x"])) {
            var reps = done[st["x"]] as Array<Number>;
            var rd = st["rd"] as Number;
            if (rd <= reps.size()) {
                w.idx = i;
                w.logSet(reps[rd - 1]);
            }
        }
    }
    w.finish(true);
}

(:testhelper)
function play(id as String, key as String, reps as Array<Number>, days as Number) as Void {
    logAndSave(sessionAgo(id, days), {key => reps});
}

// Three weekly sessions of the same reps: the first sets the total to beat, two more do not beat it.
(:testhelper)
function stall(id as String, key as String, reps as Array<Number>) as Void {
    for (var days = 21; days > 0; days -= 7) {
        play(id, key, reps, days);
    }
}

(:testhelper)
function offered(id as String, key as String) as Float? {
    var w = new Workout(id);
    return w.tryWeight(workingStep(w, key, 1));
}

(:testhelper)
function texts(items as Array) as String {
    var out = "";
    for (var i = 0; i < items.size(); i++) {
        out += row(items, i) + "|";
    }
    return out;
}

(:testhelper)
function onSet(w as Workout, key as String, round as Number) as WorkoutView {
    w.idx = workingIndex(w, key, round);
    return new WorkoutView(w);
}

const BENCH = "A.developpe-couche-halteres";
const PULL_UPS = "A.tractions-lestees";

(:test)
function testSetBelowTheTopAimsOneRepOverLastTime(logger as Test.Logger) as Boolean {
    setUpStore();
    play("A", BENCH, [7, 6, 8] as Array<Number>, 7);
    var w = new Workout("A");
    var v = onSet(w, BENCH, 1);
    Test.assert(texts(v.setItems(w.step())).find("|Vise 8|Dernier 7 6 8 | RIR 2-3|") != null);
    Test.assertEqual(w.aim(workingStep(w, BENCH, 2)), 7);
    Test.assert(w.aim(workingStep(w, BENCH, 3)) == null);   // already at the top
    // The count starts from what was done, and turns green once the target is reached.
    v.select();
    Test.assertEqual(v.reps, 7);
    Test.assertEqual(row(v.logItems(w.step()), 3), "vise 8 @ 30 kg/main");
    Test.assertEqual(color(v.logItems(w.step()), 2), Graphics.COLOR_WHITE);
    v.adjust(1);
    Test.assertEqual(color(v.logItems(w.step()), 2), Graphics.COLOR_GREEN);
    return true;
}

(:test)
function testNoRepsKnownAtTheWeightAsksForThemFirst(logger as Test.Logger) as Boolean {
    setUpStore();
    play("A", BENCH, [7, 7] as Array<Number>, 7);
    var w = new Workout("A");
    var v = onSet(w, BENCH, 3);   // the third set was not done last time
    v.select();
    Test.assertEqual(row(v.logItems(w.step()), 2), "?");
    v.select();   // START waits for a count
    Test.assertEqual(v.mode, MODE_LOG);
    Test.assertEqual(w.logged.size(), 0);
    v.adjust(1);
    Test.assertEqual(v.reps, 6);

    v = onSet(w, BENCH, 1);
    v.adjust(-1);   // another weight than last time's: its reps say nothing of this one
    Test.assert(texts(v.setItems(w.step())).find("Vise") == null);
    v.select();
    Test.assertEqual(v.reps, -1);
    v.adjust(-1);
    Test.assertEqual(v.reps, 5);
    return true;
}

(:test)
function testTwoSessionsWithoutProgressOfferTheNextLoad(logger as Test.Logger) as Boolean {
    setUpStore();
    play("A", BENCH, [7, 7, 6] as Array<Number>, 21);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 14);
    Test.assert(offered("A", BENCH) == null);   // one session without progress
    play("A", BENCH, [6, 7, 7] as Array<Number>, 7);
    var w = new Workout("A");
    var v = onSet(w, BENCH, 1);
    var shown = texts(v.setItems(w.step()));
    Test.assert(shown.find("|32 kg/main|Essaie, ou BAS : 30 kg|RIR 1|") != null);
    Test.assertEqual(w.weightOf(BENCH), 30.0);   // nothing is raised until the try is held
    Test.assert(w.tryWeight(workingStep(w, BENCH, 2)) == null);
    v.select();
    Test.assertEqual(v.reps, -1);
    Test.assertEqual(row(v.logItems(w.step()), 3), "cible 6-8 @ 32 kg/main");

    // One more rep in total is progress.
    setUpStore();
    play("A", BENCH, [7, 7, 6] as Array<Number>, 21);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 14);
    play("A", BENCH, [7, 7, 7] as Array<Number>, 7);
    Test.assert(offered("A", BENCH) == null);
    return true;
}

(:test)
function testHeldTryRaisesOneStep(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 0);
    var v = onSet(w, BENCH, 1);
    v.select();
    v.adjust(1);   // "?" -> 6, the bottom of the range
    v.select();
    w.idx = workingIndex(w, BENCH, 2);
    v.mode = MODE_STEP;
    Test.assert(texts(v.setItems(w.step())).find("|30 kg/main|Retour a 30, vise 8|") != null);
    logAndSave(w, {});
    Test.assertEqual(Store.getWeight(BENCH, 0.0), 32.0);
    Test.assertEqual(Store.getHint(BENCH), "+2 kg, repars a 6 reps");
    var rec = Store.getHistory(Store.historyCount() - 1) as Dictionary;
    var sets = rec["sets"] as Array<Dictionary>;
    Test.assertEqual(sets[0]["w"], 32.0);
    return true;
}

// The same with the other sets done too: held on the first one, the others back at the working weight, one step only.
(:test)
function testHeldTryWithEverySetAtTheTopRaisesOneStepOnly(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    play("A", BENCH, [8, 8, 8] as Array<Number>, 0);
    Test.assertEqual(Store.getWeight(BENCH, 0.0), 32.0);
    return true;
}

(:test)
function testFailedTryKeepsTheWeightAndRestartsTheCount(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    play("A", BENCH, [5, 7, 6] as Array<Number>, 3);
    Test.assertEqual(new Workout("A").weightOf(BENCH), 30.0);
    Test.assert(Store.getHint(BENCH) == null);
    var last = Store.getLast(BENCH) as Array<Number>;
    Test.assertEqual(last[0], 7);   // the first set keeps what it did at 30 kg, not the 5 reps at 32
    Test.assertEqual(last[2], 6);
    var after = new Workout("A");
    Test.assertEqual(after.lastReps(workingStep(after, BENCH, 1)), 7);
    Test.assert(offered("A", BENCH) == null);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 2);
    Test.assert(offered("A", BENCH) == null);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 1);
    Test.assertEqual(offered("A", BENCH), 32.0);
    return true;
}

// The approved plan: a count only for reps done at this weight on this set, "?" otherwise.
(:test)
function testRepsAreThoseOfTheSameSetAtTheSameWeight(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = sessionAgo("A", 7);   // 7 at 30 kg, then two sets at 32
    w.idx = workingIndex(w, BENCH, 1);
    w.logSet(7);
    onSet(w, BENCH, 2).adjust(1);
    w.idx = workingIndex(w, BENCH, 2);
    w.logSet(6);
    w.idx = workingIndex(w, BENCH, 3);
    w.logSet(5);
    w.finish(true);
    w = new Workout("A");
    var st = workingStep(w, BENCH, 1);
    Test.assert(w.lastReps(st) == null);   // the 7 reps were done at 30 kg
    Test.assert(w.aim(st) == null);
    Test.assertEqual(w.lastReps(workingStep(w, BENCH, 2)), 6);
    return true;
}

(:test)
function testASkippedFirstSetDoesNotShiftTheOthers(logger as Test.Logger) as Boolean {
    setUpStore();
    var w = sessionAgo("A", 7);
    w.idx = workingIndex(w, BENCH, 2);
    w.logSet(8);
    w.idx = workingIndex(w, BENCH, 3);
    w.logSet(6);
    w.finish(true);
    w = new Workout("A");
    Test.assert(w.lastReps(workingStep(w, BENCH, 1)) == null);
    Test.assertEqual(w.lastReps(workingStep(w, BENCH, 2)), 8);
    Test.assertEqual(w.lastReps(workingStep(w, BENCH, 3)), 6);
    return true;
}

(:test)
function testAFailedTryThenALighterWeightOffersNoOlderReps(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 1);
    w.idx = workingIndex(w, BENCH, 1);
    w.logSet(5);
    onSet(w, BENCH, 2).adjust(-1);
    w.logSet(8);
    w.idx = workingIndex(w, BENCH, 3);
    w.logSet(8);
    w.finish(true);
    Test.assertEqual((Store.getLast(BENCH) as Array<Number>)[0], 5);
    w = new Workout("A");
    Test.assertEqual(w.weightOf(BENCH), 28.0);
    Test.assert(w.lastReps(workingStep(w, BENCH, 1)) == null);
    Test.assertEqual(w.lastReps(workingStep(w, BENCH, 2)), 8);
    return true;
}

// The approved plan lets a try be refused; the picker is the other way to choose the working weight.
(:test)
function testPickingTheWorkingWeightOnATryRefusesIt(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 1);
    w.idx = workingIndex(w, BENCH, 1);
    Test.assert(w.tryWeight(w.step()) != null);
    w.setWeight(BENCH, 30.0);
    Test.assert(w.tryWeight(w.step()) == null);
    w.logSet(7);
    Test.assertEqual(w.logged[0]["w"], 30.0);
    w.finish(true);
    Test.assert(Store.getRefusal(BENCH) != null);
    return true;
}

// The approved plan: a weight chosen after the try stands.
(:test)
function testAWeightChosenAfterAHeldTryIsNotRaisedAgain(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 1);
    w.idx = workingIndex(w, BENCH, 1);
    w.logSet(7);
    onSet(w, BENCH, 2).adjust(1);   // UP to 32 for the other sets
    w.logSet(7);
    w.idx = workingIndex(w, BENCH, 3);
    w.logSet(6);
    w.finish(true);
    Test.assertEqual(Store.getWeight(BENCH, 0.0), 32.0);
    return true;
}

(:test)
function testATryAtTheTopThenAnotherWeightDoesNotRaise(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 1);
    w.idx = workingIndex(w, BENCH, 1);
    w.logSet(8);
    onSet(w, BENCH, 2).adjust(-1);
    w.logSet(8);
    w.idx = workingIndex(w, BENCH, 3);
    w.logSet(8);
    w.finish(true);
    Test.assertEqual(Store.getWeight(BENCH, 0.0), 28.0);
    return true;
}

(:test)
function testAFailedTryAloneChangesNoReps(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    play("A", BENCH, [5] as Array<Number>, 1);
    var w = new Workout("A");
    Test.assertEqual(w.lastReps(workingStep(w, BENCH, 1)), 7);
    Test.assertEqual(w.lastReps(workingStep(w, BENCH, 3)), 6);
    return true;
}

// DOWN on the offer, then the session done at the working weight.
(:testhelper)
function refuse(days as Number) as Void {
    var w = sessionAgo("A", days);
    var v = onSet(w, BENCH, 1);
    Test.assert(w.tryWeight(w.step()) != null);
    v.adjust(-1);
    Test.assertEqual(w.weightOf(BENCH), 30.0);
    Test.assert(texts(v.setItems(w.step())).find("|30 kg/main|Vise 8|") != null);
    logAndSave(w, {BENCH => [7, 7, 6] as Array<Number>});
}

(:test)
function testRefusedTryReturnsOnceThenPauses(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    refuse(6);
    Test.assertEqual(offered("A", BENCH), 32.0);   // back at the next session
    refuse(5);
    Test.assert(offered("A", BENCH) == null);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 4);
    Test.assert(offered("A", BENCH) == null);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 3);
    Test.assertEqual(offered("A", BENCH), 32.0);
    refuse(2);
    Test.assertEqual(offered("A", BENCH), 32.0);   // a first refusal again
    return true;
}

// The copy the server takes and the session record keep the fields they had: it refuses an unknown one.
(:test)
function testRefusalStaysOnTheWatch(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    refuse(1);
    var x = Loads.snapshot()["x"] as Dictionary;
    var fields = (x[BENCH] as Dictionary).keys();
    for (var i = 0; i < fields.size(); i++) {
        Test.assert(["w", "l", "lw", "h", "p"].indexOf(fields[i]) >= 0);
    }
    var rec = Store.getHistory(Store.historyCount() - 1) as Dictionary;
    Test.assertEqual(rec.size(), 4);   // id, start, dur, sets
    Test.assertEqual(((rec["sets"] as Array)[0] as Dictionary).size(), 4);
    return true;
}

(:test)
function testSkippedTryIsNoRefusal(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 1);
    w.idx = workingIndex(w, BENCH, 2);
    w.logSet(7);
    w.finish(true);
    Test.assert(Store.getRefusal(BENCH) == null);
    Test.assertEqual(offered("A", BENCH), 32.0);
    return true;
}

(:test)
function testShortenedAndSwappedSessionsDoNotCount(logger as Test.Logger) as Boolean {
    setUpStore();
    play("A", BENCH, [7, 7, 6] as Array<Number>, 28);
    play("A", BENCH, [7, 7] as Array<Number>, 21);   // cut short
    var w = sessionAgo("A", 14);   // the third set went to the barbell
    w.idx = workingIndex(w, BENCH, 1);
    w.logSet(7);
    w.idx = workingIndex(w, BENCH, 2);
    w.logSet(7);
    var barbell = "A.developpe-couche-halteres~developpe-couche-barre";
    w.swapExercise(BENCH, barbell, workingIndex(w, BENCH, 3));
    logAndSave(w, {barbell => [8, 8, 8] as Array<Number>});
    play("A", BENCH, [7, 7, 6] as Array<Number>, 7);
    Test.assert(offered("A", BENCH) == null);   // one complete session without progress so far
    play("A", BENCH, [7, 7, 6] as Array<Number>, 3);
    Test.assertEqual(offered("A", BENCH), 32.0);
    return true;
}

// Lowering the weight for pain: the count starts again, back at the old weight too.
(:test)
function testALowerWeightRestartsTheCount(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = sessionAgo("A", 3);
    onSet(w, BENCH, 2).adjust(-1);
    logAndSave(w, {BENCH => [7, 7, 6] as Array<Number>});
    Test.assert(offered("A", BENCH) == null);
    w = new Workout("A");
    w.setWeight(BENCH, 30.0);
    Test.assert(offered("A", BENCH) == null);
    return true;
}

(:test)
function testThreeWeeksAwayDropsTargetAndTry(logger as Test.Logger) as Boolean {
    setUpStore();
    for (var days = 36; days > 21; days -= 7) {
        play("A", BENCH, [7, 7, 6] as Array<Number>, days);
    }
    var w = new Workout("A");
    var st = workingStep(w, BENCH, 1);
    Test.assert(w.tryWeight(st) == null);
    Test.assert(w.aim(st) == null);
    Test.assertEqual(w.lastReps(st), 7);   // still what was done at this weight
    return true;
}

(:test)
function testTryNeedsEverySetInRangeAndATotalNearTheBest(logger as Test.Logger) as Boolean {
    setUpStore();
    stall("A", BENCH, [8, 7, 5] as Array<Number>);   // a set below the range
    Test.assert(offered("A", BENCH) == null);
    setUpStore();
    play("A", BENCH, [7, 7, 7] as Array<Number>, 21);
    play("A", BENCH, [7, 7, 6] as Array<Number>, 14);
    play("A", BENCH, [7, 6, 6] as Array<Number>, 7);   // two under the best
    Test.assert(offered("A", BENCH) == null);
    return true;
}

// Calves and Face pull keep two reps in reserve, bodyweight work has no load: a target, never a try.
(:test)
function testExcludedExercisesGetTheTargetOnly(logger as Test.Logger) as Boolean {
    // session, exercise, working weight, reps of each set, target of the first set
    var cases = [["B", "B.mollets", 30.0, 12, 13], ["A", "A.face-pull", 30.0, 16, 17],
                 ["C", "C.tractions-poids-du-corps", null, 10, 11]];
    for (var i = 0; i < cases.size(); i++) {
        var id = cases[i][0] as String;
        var key = cases[i][1] as String;
        var n = cases[i][3] as Number;
        setUpStore();
        if (cases[i][2] != null) {
            Store.setWeight(key, cases[i][2] as Float);
        }
        stall(id, key, (key.equals("A.face-pull") ? [n, n] : [n, n, n]) as Array<Number>);
        var w = new Workout(id);
        var st = workingStep(w, key, 1);
        Test.assert(w.tryWeight(st) == null);
        Test.assertEqual(w.aim(st), cases[i][4] as Number);
    }
    setUpStore();
    stall("S1", "S1.tractions-poitrine-barre", [3, 3, 3, 3] as Array<Number>);   // a bonus session
    var bonus = new Workout("S1");
    Test.assert(bonus.aim(workingStep(bonus, "S1.tractions-poitrine-barre", 1)) == null);
    return true;
}

(:test)
function testAStepOverATenthWaitsForTheFirstSetAtTheTop(logger as Test.Logger) as Boolean {
    var raise = "A.elevations-laterales-halteres";   // 1 kg on 8 is 12%, range 12-20
    setUpStore();
    Store.setWeight(raise, 8.0);
    stall("A", raise, [14, 13, 13] as Array<Number>);
    Test.assert(offered("A", raise) == null);
    setUpStore();
    Store.setWeight(raise, 8.0);
    stall("A", raise, [20, 13, 13] as Array<Number>);
    Test.assertEqual(offered("A", raise), 9.0);
    setUpStore();
    stall("A", PULL_UPS, [6, 6, 6] as Array<Number>);   // added load: +2.5 on +7.5 is small beside the body
    Test.assertEqual(offered("A", PULL_UPS), 10.0);
    return true;
}

(:testhelper)
function stallSuperset() as Void {
    for (var days = 21; days > 0; days -= 7) {
        logAndSave(sessionAgo("A", days), {PULL_UPS => [6, 6, 6] as Array<Number>, BENCH => [7, 7, 6] as Array<Number>});
    }
}

(:test)
function testSupersetGetsOneTry(logger as Test.Logger) as Boolean {
    setUpStore();
    stallSuperset();
    var w = new Workout("A");
    Test.assertEqual(w.tryWeight(workingStep(w, PULL_UPS, 1)), 10.0);
    Test.assert(w.tryWeight(workingStep(w, BENCH, 1)) == null);
    onSet(w, PULL_UPS, 1).adjust(-1);   // refused: the partner does not get one instead
    Test.assert(w.tryWeight(workingStep(w, BENCH, 1)) == null);

    w = new Workout("A");
    var v = onSet(w, PULL_UPS, 1);
    v.adjust(1);   // the owner's own weight, one step past the one on screen
    Test.assertEqual(w.weightOf(PULL_UPS), 12.5);
    Test.assert(w.tryWeight(w.step()) == null);
    Test.assert(w.tryWeight(workingStep(w, BENCH, 1)) == null);
    return true;
}

// The try is announced before the superset and on the rest that leads to it, which keeps its full-size countdown.
(:test)
function testRestsAnnounceTheTry(logger as Test.Logger) as Boolean {
    var dc = (Graphics.createBufferedBitmap({:width => 454, :height => 454}).get() as Graphics.BufferedBitmap).getDc();
    setUpStore();
    stall("A", BENCH, [7, 7, 6] as Array<Number>);
    var w = new Workout("A");
    var v = restBeforeBlock(w, "A1");
    var items = v.shownPreviewItems(dc, v.introAfterRest());
    Test.assert(texts(items).find("Developpe couche halteres Essai 32\u00A0kg/main|") != null);
    var drawn = Fmt.layout(dc, items, 22 + dc.getFontHeight(Graphics.FONT_XTINY), dc.getHeight() - 50);
    Test.assertEqual((drawn[0] as Array<Number>)[0], Graphics.FONT_LARGE);

    v = restAfter(w, workingIndex(w, PULL_UPS, 1));
    Test.assertEqual(row(v.restItems(), 3), "Developpe couche halteres Essai 32\u00A0kg/main\u00A0x6-8");
    Test.assertEqual(color(v.restItems(), 3), Graphics.COLOR_GREEN);
    var above = v.fitsAboveHint(dc, v.restItems());
    var top = above ? 30 + dc.getFontHeight(Graphics.FONT_XTINY) : 22 + dc.getFontHeight(Graphics.FONT_XTINY);
    var bottom = dc.getHeight() - (above ? 50 + dc.getFontHeight(Graphics.FONT_XTINY) : 50);
    Test.assert(Fmt.fits(dc, v.restItems(), top, bottom, 10));
    Test.assertEqual((Fmt.layout(dc, v.restItems(), top, bottom)[0] as Array<Number>)[1], Graphics.FONT_NUMBER_HOT);
    return true;
}
