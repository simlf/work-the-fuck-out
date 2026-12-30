import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Timer;
import Toybox.WatchUi;

// The drawing of the exercise on screen, one pose a second. A pose is loaded when it is first shown, so that no
// frame waits for more than one image, and the poses are let go when another exercise takes their place.
class Drawing {
    var name as String? = null;
    var ids as Array<ResourceId>? = null;
    var poses as Array = [];
    var frame as Number = 0;

    // False when the exercise has no drawing.
    function use(exercise as String) as Boolean {
        if (name == null || !(name as String).equals(exercise)) {
            name = exercise;
            ids = Drawings.of(exercise);
            frame = 0;
            poses = [];
            if (ids != null) {
                for (var i = 0; i < ids.size(); i++) {
                    poses.add(null);
                }
            }
        }
        return ids != null;
    }

    // Centred between `top` and `bottom`, scaled down when a long name leaves less room than it is tall.
    function draw(dc as Graphics.Dc, top as Number, bottom as Number) as Void {
        var all = ids as Array<ResourceId>;
        var i = frame % all.size();
        if (poses[i] == null) {
            poses[i] = WatchUi.loadResource(all[i]);
        }
        var held = poses[i];
        var bitmap = (held instanceof Graphics.BitmapReference ? held.get() : held) as WatchUi.BitmapResource;
        var w = bitmap.getWidth();
        var h = bitmap.getHeight();
        var room = bottom - top;
        if (h > room) {
            dc.drawScaledBitmap((dc.getWidth() - w * room / h) / 2, top, w * room / h, room, bitmap);
        } else {
            dc.drawBitmap((dc.getWidth() - w) / 2, top + (room - h) / 2, bitmap);
        }
    }
}

// An exercise name above its drawing, smaller when it would take more than two lines, so the drawing keeps its
// room. Returns where it ends.
function drawName(dc as Graphics.Dc, name as String, top as Number, maxW as Number) as Number {
    var font = Graphics.FONT_TINY;
    var text = Fmt.wrap(dc, name, font, maxW);
    var height = dc.getTextDimensions(text, font)[1];
    if (height > 2 * dc.getFontHeight(font)) {
        font = Graphics.FONT_XTINY;
        text = Fmt.wrap(dc, name, font, maxW);
        height = dc.getTextDimensions(text, font)[1];
    }
    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
    dc.drawText(dc.getWidth() / 2, top, font, text, Graphics.TEXT_JUSTIFY_CENTER);
    return top + height;
}

// "Voir le mouvement": one exercise of the workout underneath, drawn with its load and reps in large type, and
// on a rest with the ring and the countdown. The workout's own clock keeps running through it.
class MovementView extends WatchUi.View {
    var host as WorkoutView;
    var at as Number;   // the step of the set it shows
    var drawing as Drawing = new Drawing();
    var ticker as Timer.Timer;

    function initialize(workout as WorkoutView, step as Number) {
        View.initialize();
        host = workout;
        at = step;
        ticker = new Timer.Timer();
    }

    function onShow() as Void {
        ticker.start(method(:onTick), 1000, true);
    }

    function onHide() as Void {
        ticker.stop();
    }

    function onTick() as Void {
        if (tick()) {
            ticker.stop();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }

    // One second of the workout underneath, which is not shown and so does not tick by itself. True when what
    // the page was opened on is over (the rest ran out, or a hold's countdown did) and the page has to close.
    function tick() as Boolean {
        var mode = host.mode;
        var idx = host.w.idx;
        var legTwo = host.legTwo;
        drawing.frame += 1;
        host.onTick();
        return host.mode != mode || host.w.idx != idx || host.legTwo != legTwo;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var resting = host.mode == MODE_REST;
        if (resting) {
            host.drawArc(dc, Graphics.COLOR_BLUE);
        }
        var cx = dc.getWidth() / 2;
        var name = host.stepName(at);
        // The screen is round: the first and last lines sit far enough from its edge not to be cut.
        var nameBottom = drawName(dc, name, 40, dc.getWidth() * 5 / 8);

        var bottomFont = resting ? Graphics.FONT_MEDIUM : Graphics.FONT_XTINY;
        var bottomTop = dc.getHeight() - (resting ? 45 : 22) - dc.getFontHeight(bottomFont);
        dc.setColor(resting ? Graphics.COLOR_BLUE : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, bottomTop, bottomFont, resting ? "REPOS " + Fmt.mmss(host.remainingS()) : "BACK retour",
                    Graphics.TEXT_JUSTIFY_CENTER);

        var maxW = dc.getWidth() * 3 / 4;
        var load = host.loadLine(at);
        // "poids ?" wraps as one word.
        var question = load.find(" ?");
        if (question != null) {
            load = load.substring(0, question) + "\u00A0?";
        }
        var font = dc.getTextWidthInPixels(load, Graphics.FONT_LARGE) <= maxW ? Graphics.FONT_LARGE : Graphics.FONT_SMALL;
        var text = Fmt.wrap(dc, load, font, maxW);
        var loadTop = bottomTop - dc.getTextDimensions(text, font)[1];
        dc.setColor(host.loadMissing(host.w.steps[at]) ? Graphics.COLOR_YELLOW : Graphics.COLOR_WHITE,
                    Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, loadTop, font, text, Graphics.TEXT_JUSTIFY_CENTER);

        if (drawing.use(name)) {
            drawing.draw(dc, nameBottom, loadTop);
        }
    }
}

class MovementDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onBack() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}

// Opens the page over the pause menu, which it replaces so that BACK returns to the workout. A superset asks
// which of its exercises first.
function openMovement(view as WorkoutView) as Void {
    var steps = view.movements();
    if (steps.size() == 1) {
        var page = new MovementView(view, steps[0]);
        WatchUi.switchToView(page, new MovementDelegate(), WatchUi.SLIDE_LEFT);
        return;
    }
    var menu = new WatchUi.Menu2({:title => "Quel exercice ?"});
    for (var i = 0; i < steps.size(); i++) {
        menu.addItem(new WatchUi.MenuItem(view.stepName(steps[i]), null, steps[i], {}));
    }
    WatchUi.pushView(menu, new MovementMenuDelegate(view), WatchUi.SLIDE_LEFT);
}

class MovementMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view as WorkoutView;

    function initialize(v as WorkoutView) {
        Menu2InputDelegate.initialize();
        view = v;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);   // the question, leaving the pause menu on top
        WatchUi.switchToView(new MovementView(view, item.getId() as Number), new MovementDelegate(), WatchUi.SLIDE_LEFT);
    }
}
