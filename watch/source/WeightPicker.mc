import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Two-column picker (tens + remainder) so a 60 kg load is two scrolls, not 24 presses.
class ValueFactory extends WatchUi.PickerFactory {
    var values as Array<Float>;

    function initialize(v as Array<Float>) {
        PickerFactory.initialize();
        values = v;
    }

    function getSize() as Number {
        return values.size();
    }

    function getValue(index as Number) as Object? {
        return values[index];
    }

    function getDrawable(index as Number, selected as Boolean) as WatchUi.Drawable? {
        return new WatchUi.Text({
            :text => Fmt.kg(values[index]),
            :color => Graphics.COLOR_WHITE,
            :font => Graphics.FONT_NUMBER_MEDIUM,
            :locX => WatchUi.LAYOUT_HALIGN_CENTER,
            :locY => WatchUi.LAYOUT_VALIGN_CENTER
        });
    }
}

function pushWeightPicker(view as WorkoutView, key as String) as Void {
    var w = view.w;
    var inc = w.incOf(key);
    var cur = w.weightOf(key);
    var current = cur == null ? 0.0 : cur;

    var tens = [] as Array<Float>;
    for (var i = 0; i <= 25; i++) {
        tens.add(i * 10.0);
    }
    var units = [] as Array<Float>;
    var u = 0.0;
    while (u < 10.0) {
        units.add(u);
        u += inc;
    }
    var tenIdx = (current / 10).toNumber();
    if (tenIdx > 25) {
        tenIdx = 25;
    }
    var rem = current - tenIdx * 10;
    var unitIdx = 0;
    for (var i = 0; i < units.size(); i++) {
        if (units[i] <= rem + 0.01) {
            unitIdx = i;
        }
    }

    var picker = new WatchUi.Picker({
        :title => new WatchUi.Text({
            :text => w.isAdded(key) ? "Lest (kg)" : (w.isPerHand(key) ? "Par main (kg)" : "Poids (kg)"),
            :color => Graphics.COLOR_ORANGE,
            :font => Graphics.FONT_SMALL,
            :locX => WatchUi.LAYOUT_HALIGN_CENTER,
            :locY => WatchUi.LAYOUT_VALIGN_BOTTOM
        }),
        :pattern => [new ValueFactory(tens), new ValueFactory(units)],
        :defaults => [tenIdx, unitIdx]
    });
    WatchUi.pushView(picker, new WeightPickerDelegate(view, key), WatchUi.SLIDE_UP);
}

class WeightPickerDelegate extends WatchUi.PickerDelegate {
    var view as WorkoutView;
    var key as String;

    function initialize(v as WorkoutView, k as String) {
        PickerDelegate.initialize();
        view = v;
        key = k;
    }

    function onAccept(values as Array) as Boolean {
        var total = (values[0] as Float) + (values[1] as Float);
        view.w.setWeight(key, total);
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }

    function onCancel() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}
