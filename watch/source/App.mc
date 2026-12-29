import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Timer;
import Toybox.WatchUi;

class WorkoutApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
        syncNow();
        labProbe();
    }

    // Server settings edited in Garmin Connect (or the simulator): try them right away.
    function onSettingsChanged() as Void {
        syncNow();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        startAutopilot();
        return [new StartView(), new StartDelegate()];
    }
}

var gView as WorkoutView? = null;

// `mise run lab` build only: a few seconds after start, saves one short session as if it had just been
// done, to watch the upload reach the local server. Nothing of this is in the real app.
(:nolab)
function labProbe() as Void {}

(:lab)
var gLab as LabProbe? = null;

(:lab)
function labProbe() as Void {
    gLab = new LabProbe();
}

(:lab)
class LabProbe {
    var timer as Timer.Timer;

    function initialize() {
        timer = new Timer.Timer();
        timer.start(method(:session), 8000, false);
    }

    function session() as Void {
        var w = new Workout("A");
        w.logged.add({"k" => "A.squat", "r" => 8, "rd" => 1, "w" => 80.0});
        w.logged.add({"k" => "A.squat", "r" => 7, "rd" => 2, "w" => 80.0});
        w.finish(true);
    }
}

(:nopilot)
function startAutopilot() as Void {}

function startWorkout(id as String) as Void {
    var w = new Workout(id);
    w.startRecording();
    var v = new WorkoutView(w);
    gView = v;
    WatchUi.pushView(v, new WorkoutDelegate(v), WatchUi.SLIDE_LEFT);
}

// What START begins: today's strength session from the plan when the agenda has one, else the next in the rotation.
function sessionToDo() as String {
    var today = Today.session(Today.items(Fmt.localDate()));
    return today != null ? today : Store.nextSession();
}

// What UP picked on the home screen: true for the run line, null while nothing was picked.
var gRunFocus as Boolean? = null;

// Whether START is on the run line. Never without a workout file to start; with one, the run line has it from the
// outset on a day with no strength session planned.
function runFocused(date as String) as Boolean {
    if (RunFile.workout(date) == null) {
        return false;
    }
    var picked = gRunFocus;
    return picked != null ? picked : Today.session(Today.items(date)) == null;
}

// START on the run line: the run's note first when it has one, then native Run.
function startRun(date as String) as Void {
    var run = Today.run(Today.items(date));
    if (run != null && run["o"] instanceof String) {
        var v = new RunNoteView(date, run);
        WatchUi.pushView(v, new RunNoteDelegate(v), WatchUi.SLIDE_LEFT);
    } else {
        RunFile.handOver(date, Today.updatedAt(date));
    }
}

// Home screen: the session to do, then today's runs and other cardio from the agenda, then the sync state.
class StartView extends WatchUi.View {
    function initialize() {
        View.initialize();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var date = Fmt.localDate();
        var items = Today.items(date);
        var ready = RunFile.workout(date) != null;
        var onRun = runFocused(date);
        var planned = Today.session(items);
        var id = planned != null ? planned : Store.nextSession();
        var name = Program.nameOf(id);
        var dash = name.find(" - ");
        var subtitle = dash == null ? name : name.substring(dash + 3, name.length());
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var fh = dc.getFontHeight(Graphics.FONT_XTINY);
        var rows = [
            [Graphics.FONT_XTINY, Graphics.COLOR_LT_GRAY, planned != null ? "Aujourd'hui" : "Prochaine seance"],
            [Graphics.FONT_LARGE, onRun ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_ORANGE, id]
        ];
        var extra = Today.cardio(items);
        if (extra.size() == 0) {
            rows.add([Graphics.FONT_XTINY, Graphics.COLOR_WHITE, subtitle]);   // no room for it next to a run
        }
        var run = Today.run(items);
        if (ready && run != null && extra.indexOf(run) >= 2) {
            extra = [extra[0], run];   // the run that can be started is always on screen
        }
        for (var i = 0; i < extra.size() && i < 2; i++) {
            var d = Today.describe(extra[i]);
            var picked = onRun && extra[i] == run;
            rows.add([Graphics.FONT_XTINY, picked ? Graphics.COLOR_YELLOW : Graphics.COLOR_GREEN,
                      picked ? "> " + d[0] + " <" : d[0]]);
            if (d[1].length() > 0) {
                rows.add([Graphics.FONT_XTINY, Graphics.COLOR_LT_GRAY, d[1]]);
            }
        }
        var status = syncLabel();
        if (status.length() > 0) {
            rows.add([Graphics.FONT_XTINY, Graphics.COLOR_DK_GRAY, status]);
        }
        Fmt.stack(dc, rows, 30 + fh, dc.getHeight() - 30 - 2 * fh);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var hint = "START go\nBAS autre";
        if (ready) {
            hint = onRun ? "START course\nHAUT muscu" : "START go - BAS autre\nHAUT course";
        }
        dc.drawText(dc.getWidth() / 2, dc.getHeight() - 22 - 2 * fh, Graphics.FONT_XTINY, hint, Graphics.TEXT_JUSTIFY_CENTER);
    }
}

class StartDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onSelect() as Boolean {
        var date = Fmt.localDate();
        if (runFocused(date)) {
            startRun(date);
        } else {
            startWorkout(sessionToDo());
        }
        return true;
    }

    // UP moves START between the strength session and the run line, when the run can be started.
    function onPreviousPage() as Boolean {
        var date = Fmt.localDate();
        if (RunFile.workout(date) == null) {
            return false;
        }
        gRunFocus = !runFocused(date);
        WatchUi.requestUpdate();
        return true;
    }

    function onNextPage() as Boolean {
        return onMenu();
    }

    function onMenu() as Boolean {
        var menu = new WatchUi.Menu2({:title => "Seance"});
        var ids = Program.ids();
        var names = Program.names();
        for (var i = 0; i < ids.size() && i < names.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(ids[i], names[i], ids[i], {}));
        }
        menu.addItem(new WatchUi.MenuItem("Synchro", syncLabel(), "sync", {}));
        WatchUi.pushView(menu, new SessionMenuDelegate(), WatchUi.SLIDE_UP);
        return true;
    }
}

class SessionMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        var id = item.getId() as String;
        if (id.equals("sync")) {
            syncNow();
            return;
        }
        startWorkout(id);
    }
}
