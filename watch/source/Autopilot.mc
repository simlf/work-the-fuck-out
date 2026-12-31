import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Demo build only (make demo): presses through the screens every 3 s so the
// simulator can be screenshotted without keyboard access. Never in the real app.
(:pilot) var gPilot as Autopilot? = null;

(:pilot)
function startAutopilot() as Void {
    gPilot = new Autopilot();
}

(:pilot)
class Autopilot {
    var n as Number = 0;
    var timer as Timer.Timer;

    function initialize() {
        timer = new Timer.Timer();
        timer.start(method(:tick), 3000, true);
    }

    function toWorkingSet(v as WorkoutView) as Void {
        while (!(v.w.step()["t"] as String).equals("s")) {
            v.w.advance();
        }
        v.mode = MODE_STEP;
    }

    function tick() as Void {
        n += 1;
        System.println("pilot " + n);
        var v = gView;
        if (n == 1) {
            startWorkout("A");                 // 01 warm-up step (timed)
            return;
        }
        if (v == null) {
            return;
        }
        if (n == 2) { v.select(); }            // warm-up countdown
        if (n == 3) { v.select(); }            // next warm-up step (reps)
        if (n == 4) { v.skipBlock(); }         // A1 intro: superset, 3 rounds
        if (n == 5) { v.select(); }            // ramp 1/2 pull-ups, bodyweight
        if (n == 6) { v.select(); }            // rest 45 s
        if (n == 7) { v.nextStep(); }          // ramp 2/2 pull-ups +5 kg
        if (n == 8) { v.nextStep(); }          // ramp 1/3 bench, load unknown
        if (n == 9) { toWorkingSet(v); }       // working set pull-ups +10 kg
        if (n == 10) { v.select(); }           // reps entry
        if (n == 11) {                         // transition rest 15 s
            if (v.reps < 0) { v.adjust(1); }   // a fresh watch knows no reps: START waits for a count
            v.select();
        }
        if (n == 12) { v.nextStep(); }         // bench press
        if (n == 13) {                         // rest before A2: previews the block (loads, first warm-up weight)
            while (!(v.w.step()["b"] as String).equals("A2")) { v.w.advance(); }
            v.w.idx -= 1;
            v.startCountdown(120, MODE_REST);
        }
        if (n == 14) { pushSwapMenu(v, null, 1); }   // "machine prise" during the rest: pick the exercise
        if (n == 15) {                         // (the real flow pops the pause menu too)
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            v.swap("A.squat", "A.squat~hack-squat-machine");   // the rest now previews the alternative
        }
        if (n == 16) { v.select(); }           // rest ended: first ramp-up of the alternative, no intro
        if (n == 18) {                         // B: leg one of the Bulgarian done, the 30 s pause starts
            v.w = new Workout("B");            // (no second recording session in the simulator)
            v.w.setWeight("B.squat-bulgare", 24.0);   // the longest title: load per dumbbell
            while (!(v.w.step().hasKey("x") && (v.w.step()["x"] as String).equals("B.squat-bulgare") && (v.w.step()["t"] as String).equals("s"))) { v.w.advance(); }
            v.mode = MODE_STEP;
            v.select();
        }
        if (n == 21) { v.select(); }           // pause skipped: second leg of the same set
        if (n == 22) {                         // the note of a planned run, as START on the home screen's run line opens it
            var run = {"k" => "r", "t" => "interval", "d" => 50, "z" => 4, "x" => 10000,   // an invented run
                       "o" => "Echauffement 10 min. 5 x 4 min allure 10 km, recup 2 min. Retour au calme 10 min."};
            var note = new RunNoteView(Fmt.localDate(), run);
            WatchUi.pushView(note, new RunNoteDelegate(note), WatchUi.SLIDE_IMMEDIATE);
        }
        if (n == 23) { timer.stop(); }
    }
}
