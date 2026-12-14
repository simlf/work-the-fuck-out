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

// Home screen: the session to do, then today's runs and other cardio from the agenda, then the sync state.
class StartView extends WatchUi.View {
    function initialize() {
        View.initialize();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var items = Today.items(Fmt.localDate());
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
            [Graphics.FONT_LARGE, Graphics.COLOR_ORANGE, id]
        ];
        var extra = Today.cardio(items);
        if (extra.size() == 0) {
            rows.add([Graphics.FONT_XTINY, Graphics.COLOR_WHITE, subtitle]);   // no room for it next to a run
        }
        for (var i = 0; i < extra.size() && i < 2; i++) {
            var d = Today.describe(extra[i]);
            rows.add([Graphics.FONT_XTINY, Graphics.COLOR_GREEN, d[0]]);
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
        dc.drawText(dc.getWidth() / 2, dc.getHeight() - 22 - 2 * fh, Graphics.FONT_XTINY, "START go\nBAS autre", Graphics.TEXT_JUSTIFY_CENTER);
    }
}

class StartDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onSelect() as Boolean {
        startWorkout(sessionToDo());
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
