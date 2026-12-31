import Toybox.Activity;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

const MODE_STEP = 0;   // showing what to do next
const MODE_TIMER = 1;  // timed warm-up step or hold, counting down
const MODE_LOG = 2;    // entering reps done
const MODE_REST = 3;   // rest countdown
const MODE_DONE = 4;   // all steps done

const TARGET_MAX_S = 50 * 60;

class WorkoutView extends WatchUi.View {
    var w as Workout;
    var mode as Number = MODE_STEP;
    var reps as Number = 0;   // -1: none known at this weight, "?" until UP or DOWN
    var endMs as Number = 0;
    var totalS as Number = 0;
    var countStartMs as Number = 0;
    var warned as Boolean = false;
    // Exercises with a side_rest_s (the Bulgarian) pause between their two legs: the first press ends leg one
    // and starts that rest (legPause); when it ends the same set waits for leg two (legTwo), and the next press logs reps.
    // A per-side hold has no rest between sides: the first countdown ends on the same set (legTwo) and the next press times side two.
    var legPause as Boolean = false;
    var legTwo as Boolean = false;
    var ticker as Timer.Timer;
    var drawing as Drawing = new Drawing();   // of the warm-up step on screen

    function initialize(workout as Workout) {
        View.initialize();
        w = workout;
        ticker = new Timer.Timer();
    }

    function onShow() as Void {
        ticker.start(method(:onTick), 1000, true);
    }

    function onHide() as Void {
        ticker.stop();
    }

    // ---- state machine -------------------------------------------------

    function remainingS() as Number {
        var r = endMs - System.getTimer();
        return r <= 0 ? 0 : (r + 999) / 1000;
    }

    function startCountdown(sec as Number, m as Number) as Void {
        countStartMs = System.getTimer();
        endMs = countStartMs + sec * 1000;
        totalS = sec;
        warned = false;
        mode = m;
        WatchUi.requestUpdate();
    }

    function onTick() as Void {
        drawing.frame += 1;
        if ((mode == MODE_REST || mode == MODE_TIMER) && remainingS() == 0) {
            buzz(true);
            if (mode == MODE_TIMER) {
                timerDone();
            } else {
                restDone();
            }
        } else if (mode == MODE_REST && !warned && totalS > 20 && remainingS() <= 10) {
            warned = true;
            buzz(false);
        }
        WatchUi.requestUpdate();
    }

    function buzz(strong as Boolean) as Void {
        if (Attention has :vibrate) {
            var pattern = strong
                ? [new Attention.VibeProfile(100, 400), new Attention.VibeProfile(0, 200), new Attention.VibeProfile(100, 400)]
                : [new Attention.VibeProfile(50, 200)];
            Attention.vibrate(pattern);
        }
        if (strong && Attention has :backlight) {
            try {
                Attention.backlight(true);
            } catch (e) {
            }
        }
    }

    function timerDone() as Void {
        var st = w.step();
        if ((st["t"] as String).equals("s")) {
            if (w.exOf(st).hasKey("ps") && !legTwo) {
                // Side one of a per-side hold is over: wait on the same set for side two, logging nothing yet.
                legTwo = true;
                mode = MODE_STEP;
                WatchUi.requestUpdate();
                return;
            }
            var held = (System.getTimer() - countStartMs) / 1000;
            w.logSet(held > totalS ? totalS : held);
        }
        goRest(st["rest"] as Number);
    }

    function goRest(sec as Number) as Void {
        if (sec <= 0) {
            nextStep();
        } else {
            startCountdown(sec, MODE_REST);
        }
    }

    function restDone() as Void {
        if (legPause) {
            legPause = false;
            legTwo = true;
            mode = MODE_STEP;
            WatchUi.requestUpdate();
        } else {
            leaveRest();
        }
    }

    // Index of the intro of the block that follows the running rest, or -1 (also during the Bulgarian leg pause).
    function introAfterRest() as Number {
        if (mode != MODE_REST || legPause) {
            return -1;
        }
        var i = shownAfter(w.idx);
        return i < w.steps.size() && (w.steps[i]["t"] as String).equals("i") ? i : -1;
    }

    // The rest previews that intro, so it is the one place to swap or skip that block and leaving the rest
    // goes to its first shown step. The first block after the warm-up keeps its intro screen.
    function restSkipsIntro() as Number {
        var at = introAfterRest();
        return at >= 0 && !(w.step()["t"] as String).equals("w") ? at : -1;
    }

    // The rest is over (it ran out, START, or Passer l'etape).
    function leaveRest() as Void {
        var at = restSkipsIntro();
        if (at >= 0) {
            w.idx = at;   // advance() then lands past the intro
        }
        nextStep();
    }

    // Index of the first shown step after `from` (ramps of a swapped-in bodyweight exercise are skipped).
    function shownAfter(from as Number) as Number {
        var i = from + 1;
        while (i < w.steps.size() && w.steps[i].hasKey("sk")) {
            i += 1;
        }
        return i;
    }

    function skipStep() as Void {
        if (mode == MODE_REST) {
            leaveRest();
        } else {
            nextStep();
        }
    }

    function nextStep() as Void {
        legPause = false;
        legTwo = false;
        mode = w.advance() ? MODE_STEP : MODE_DONE;
        WatchUi.requestUpdate();
    }

    function skipBlock() as Void {
        var at = restSkipsIntro();
        if (at >= 0) {
            w.idx = at;   // the block on screen is the next one, not the one just finished
        }
        legPause = false;
        legTwo = false;
        mode = w.skipBlock() ? MODE_STEP : MODE_DONE;
        WatchUi.requestUpdate();
    }

    function select() as Void {
        if (mode == MODE_DONE) {
            finish(true);
            return;
        }
        var st = w.step();
        var t = st["t"] as String;
        if (mode == MODE_STEP) {
            if (t.equals("w")) {
                var d = st["d"] as Number?;
                if (d != null && d > 0) {
                    startCountdown(d, MODE_TIMER);
                } else {
                    goRest(st["rest"] as Number);
                }
            } else if (t.equals("r") || t.equals("i")) {
                goRest(st["rest"] as Number);
            } else {
                var e = w.exOf(st);
                if (e.hasKey("hold")) {
                    startCountdown(e["hold"] as Number, MODE_TIMER);
                } else if (e.hasKey("sr") && !legTwo) {
                    legPause = true;
                    startCountdown(e["sr"] as Number, MODE_REST);
                } else {
                    var last = w.lastReps(st);
                    reps = last == null ? -1 : last;
                    mode = MODE_LOG;
                    WatchUi.requestUpdate();
                }
            }
        } else if (mode == MODE_TIMER) {
            timerDone();
        } else if (mode == MODE_LOG) {
            if (reps < 0) {
                return;
            }
            w.logSet(reps);
            goRest(st["rest"] as Number);
        } else if (mode == MODE_REST) {
            restDone();
        }
    }

    function adjust(dir as Number) as Void {
        if (mode == MODE_LOG) {
            if (reps < 0) {
                // UP says the bottom of the range, DOWN one rep short of it.
                reps = (w.exOf(w.step())["lo"] as Number) - (dir > 0 ? 0 : 1);
            } else {
                reps += dir;
            }
            if (reps < 0) {
                reps = 0;
            }
        } else if (mode == MODE_REST) {
            endMs += dir * 15000;
            totalS += dir * 15;
            if (totalS < 1) {
                totalS = 1;
            }
        } else if (mode == MODE_STEP) {
            var key = weightedKey();
            if (key != null) {
                var offered = w.tryWeight(w.step());
                if (offered != null && dir < 0) {
                    w.decide(w.step(), :refused);
                } else {
                    // On a try, UP goes on from the load on screen.
                    var cur = offered != null ? offered : w.weightOf(key) as Float;
                    var nw = cur + dir * w.incOf(key);
                    w.setWeight(key, nw < 0 ? 0.0 : nw);
                }
            }
        }
        WatchUi.requestUpdate();
    }

    // Key of the current working set if it carries a weight, else null.
    function weightedKey() as String? {
        if (mode != MODE_STEP) {
            return null;
        }
        var st = w.step();
        var t = st["t"] as String;
        if (!t.equals("s") && !t.equals("r")) {
            return null;
        }
        var key = st["x"] as String;
        if (w.weightOf(key) == null) {
            return null;
        }
        // A warm-up asks for the working weight only until a saved session remembers one; then it just shows it.
        if (t.equals("r") && w.lastWeightOf(key) != null) {
            return null;
        }
        return key;
    }

    // Exercise keys of the upcoming step that can be swapped (a block intro lists several).
    function swappable() as Array<String> {
        var out = [] as Array<String>;
        var at = restSkipsIntro();
        if (mode != MODE_STEP && at < 0) {
            return out;
        }
        var st = at >= 0 ? w.steps[at] : w.step();
        var t = st["t"] as String;
        if (t.equals("i")) {
            var xs = st["xs"] as Array<String>;
            for (var i = 0; i < xs.size(); i++) {
                if (w.alternativesOf(xs[i]).size() > 0) {
                    out.add(xs[i]);
                }
            }
        } else if ((t.equals("r") || t.equals("s")) && w.alternativesOf(st["x"] as String).size() > 0) {
            out.add(st["x"] as String);
        }
        return out;
    }

    function swap(from as String, to as String) as Void {
        var at = restSkipsIntro();
        w.swapExercise(from, to, at >= 0 ? at : w.idx);
        if (at < 0 && (w.step() as Dictionary).hasKey("sk")) {
            nextStep();   // the current ramp-up does not exist for a bodyweight exercise
        }
        WatchUi.requestUpdate();
    }

    function finish(save as Boolean) as Void {
        ticker.stop();
        gInSession = false;
        w.finish(save);
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }

    // ---- the movement page ---------------------------------------------

    // The steps "Voir le mouvement" can show: the set on screen, or on a rest the coming one, and in a superset
    // each of its exercises. Only exercises with a drawing; none where the screen already draws it or there is no set.
    function movements() as Array<Number> {
        var out = [] as Array<Number>;
        var from = w.idx;
        if (mode == MODE_REST) {
            from = legPause ? w.idx : shownAfter(w.idx);
        } else if (mode == MODE_TIMER) {
            if (!(w.step()["t"] as String).equals("s")) {
                return out;
            }
        } else if (mode != MODE_STEP || !((w.step()["t"] as String).equals("r") || (w.step()["t"] as String).equals("s"))) {
            return out;
        }
        if (from >= w.steps.size()) {
            return out;
        }
        var found = (w.steps[from]["t"] as String).equals("w") ? [from] : blockSets(from);
        for (var i = 0; i < found.size(); i++) {
            if (Drawings.of(stepName(found[i])) != null) {
                out.add(found[i]);
            }
        }
        return out;
    }

    // For the set at step `from`, or the block introduced there: one step per exercise of a superset, else only
    // that exercise's. The step is its next set, or its last one when it has none left.
    function blockSets(from as Number) as Array<Number> {
        var block = w.steps[from]["b"] as String;
        var superset = false;
        var slots = [] as Array<String>;   // planned keys, in the block's order
        var picked = {};
        var next = {};
        for (var i = 0; i < w.steps.size(); i++) {
            var st = w.steps[i];
            if (!(st["b"] as String).equals(block)) {
                continue;
            }
            if (st.hasKey("ss") || st.hasKey("j")) {
                superset = true;
            }
            var t = st["t"] as String;
            if (st.hasKey("sk") || !(t.equals("r") || t.equals("s"))) {
                continue;
            }
            var slot = w.originOf(st["x"] as String);
            if (slots.indexOf(slot) < 0) {
                slots.add(slot);
            }
            // A swap keeps the planned exercise's finished sets: the next set, or else the latest, is the current one.
            if (!next.hasKey(slot)) {
                picked[slot] = i;
                if (i >= from) {
                    next[slot] = true;
                }
            }
        }
        var out = [] as Array<Number>;
        var own = w.steps[from].hasKey("x") ? w.originOf(w.steps[from]["x"] as String) : null;
        for (var i = 0; i < slots.size(); i++) {
            if (superset || own == null || slots[i].equals(own)) {
                out.add(picked[slots[i]] as Number);
            }
        }
        return out;
    }

    function stepName(i as Number) as String {
        var st = w.steps[i];
        return (st["t"] as String).equals("w") ? st["n"] as String : w.exOf(st)["n"] as String;
    }

    // What the step at `i` asks for, the load before the reps: "70 kg x6-10".
    function loadLine(i as Number) as String {
        var st = w.steps[i];
        var t = st["t"] as String;
        if (t.equals("w")) {
            return warmupAmount(st);
        }
        if (t.equals("r")) {
            return rampUnknown(st) ? "x" + st["r"] + ", poids ?" : rampLoad(st) + " x" + st["r"];
        }
        return loadAndTarget(st["x"] as String);
    }

    function warmupAmount(st as Dictionary) as String {
        var amount = st.hasKey("d") ? Fmt.mmss(st["d"] as Number) : "x" + st["r"];
        return st.hasKey("ps") ? amount + " /cote" : amount;
    }

    // ---- drawing -------------------------------------------------------

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        drawHeader(dc);
        if (mode == MODE_DONE) {
            drawDone(dc);
            return;
        }
        var st = w.step();
        if (mode == MODE_REST) {
            drawRest(dc);
        } else if (mode == MODE_TIMER) {
            drawTimer(dc, st);
        } else if (mode == MODE_LOG) {
            drawLog(dc, st);
        } else {
            drawStep(dc, st);
        }
    }

    // Header (clock + HR) and footer (key hints) sit at fixed spots; everything else
    // goes through Fmt.stack, which wraps and centres lines by real font height.
    function drawHeader(dc as Graphics.Dc) as Void {
        var el = w.elapsedS();
        var s = Fmt.mmss(el);
        var info = Activity.getActivityInfo();
        if (info != null && info.currentHeartRate != null) {
            s += "  FC " + info.currentHeartRate;
        }
        dc.setColor(el > TARGET_MAX_S ? Graphics.COLOR_ORANGE : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(dc.getWidth() / 2, 22, Graphics.FONT_XTINY, s, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function footer(dc as Graphics.Dc, s as String) as Void {
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(dc.getWidth() / 2, dc.getHeight() - 45 - dc.getFontHeight(Graphics.FONT_XTINY), Graphics.FONT_XTINY, s, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function body(dc as Graphics.Dc, items as Array) as Void {
        var fh = dc.getFontHeight(Graphics.FONT_XTINY);
        Fmt.stack(dc, items, 30 + fh, dc.getHeight() - 50 - fh);
    }

    // Title of a warm-up step, a warm-up set or a block intro; a working set's is setTitle.
    function label(st as Dictionary) as String {
        var t = st["t"] as String;
        if (t.equals("w")) {
            return st["lbl"] as String;
        }
        if (t.equals("r")) {
            return st["b"] + " Montee " + st["i"] + "/" + st["c"];
        }
        return st["b"] + (st.hasKey("ss") ? " Superset " : " ") + st["rc"] + (st.hasKey("ss") ? " tours" : " series");
    }

    // The last round of a block is the last set of each of its exercises.
    function isLastRound(st as Dictionary) as Boolean {
        return (st["t"] as String).equals("s") && (st["rd"] as Number) == (st["rc"] as Number);
    }

    // Title of the working set on screen, as [color, text]: its round, or in red that it is its exercise's
    // last set or the session's last one. The owner asked for both, to give everything on it and to unload
    // the bar or free the machine after it, and not to meet "Seance terminee" by surprise.
    function setTitle(st as Dictionary) as Array {
        var sessionLast = w.inLastBlock(w.idx) && setsInBlock(w.idx) == 1;
        var b = st["b"] + (st.hasKey("j") ? st["j"] as String : "");
        var s = sessionLast ? "Derniere serie de seance"
            : isLastRound(st) ? b + " Derniere serie"
            : b + (st.hasKey("j") ? " Superset tour " : " Serie ") + st["rd"] + "/" + st["rc"];
        if (w.elapsedS() > TARGET_MAX_S && (st["cut"] as Number) >= 2) {
            s += " (coupable)";
        }
        return [sessionLast || isLastRound(st) ? Graphics.COLOR_RED : Graphics.COLOR_ORANGE, s];
    }

    // Working sets from step `i` to the end of its block, step `i` included.
    function setsInBlock(i as Number) as Number {
        var n = 0;
        var b = w.steps[i]["b"] as String;
        for (var k = i; k < w.steps.size() && (w.steps[k]["b"] as String).equals(b); k++) {
            if ((w.steps[k]["t"] as String).equals("s")) {
                n += 1;
            }
        }
        return n;
    }

    // "Dernier superset, 4 series" is wider than the screen's text area, so the last block drops the noun.
    function lastBlockTitle(superset as Boolean, n as Number) as String {
        return (superset ? "Dernier superset, reste " : "Dernier exercice, reste ") + n;
    }

    // The line above the next step on a rest, as [color, text]; `i` is that step. The owner asked for the sets
    // left in the superset or exercise, not in the session, to know when its gear can be unloaded.
    function nextTitle(i as Number) as Array {
        var st = w.steps[i];
        var t = st["t"] as String;
        if (t.equals("r")) {
            // "puis 6 series" would wrap: it is wider than the screen's text area.
            return [Graphics.COLOR_LT_GRAY, "Montee " + st["i"] + "/" + st["c"] + ", reste " + setsInBlock(i)];
        }
        if (!t.equals("s")) {
            return [Graphics.COLOR_LT_GRAY, "Ensuite"];
        }
        var superset = st.hasKey("j");
        var left = setsInBlock(i);
        var last = w.inLastBlock(i);
        if (left == 1) {
            return [Graphics.COLOR_RED, last ? "Derniere serie de seance" : superset ? "Superset, derniere serie" : "Derniere serie"];
        }
        var color = isLastRound(st) ? Graphics.COLOR_RED : last ? Graphics.COLOR_ORANGE : Graphics.COLOR_LT_GRAY;
        return [color, last ? lastBlockTitle(superset, left)
            : (superset ? "Superset, reste " : "Exercice, reste ") + left + " series"];
    }

    // What a working set asks for: "x6-10", "x6-8 /cote", "0:30 tenue".
    function target(e as Dictionary) as String {
        var t = e.hasKey("hold") ? Fmt.mmss(e["hold"] as Number) + " tenue"
            : "x" + e["lo"] + (e["hi"] == e["lo"] ? "" : "-" + e["hi"]);
        return e.hasKey("ps") ? t + " /cote" : t;
    }

    // "Essai" may wrap away from its load: glued to it, the line is wider than the ring at the bottom of a rest.
    function tryText(key as String, tail as String) as String {
        return "Essai " + glue(w.weightLabel(key, (w.weightOf(key) as Float) + w.incOf(key)) + tail);
    }

    // A load without "/main", for the short lines about a try.
    function shortLoad(key as String, kg as Float) as String {
        return w.isAdded(key) ? w.weightLabel(key, kg) : Fmt.kg(kg) + " kg";
    }

    // Name, load and target of a working set of `key`, the load and target never split from each other.
    function setText(key as String) as String {
        return ((w.ex[key] as Dictionary)["n"] as String) + " " + glue(loadAndTarget(key));
    }

    function loadAndTarget(key as String) as String {
        var e = w.ex[key] as Dictionary;
        if (w.weightOf(key) == null) {
            return target(e);
        }
        var load = loadText(key);
        return load.equals("poids ?") ? target(e) + ", poids ?" : load + " " + target(e);
    }

    // The next step on a rest, on one line: the load to put on, never a share of one, and what to do with it. While the
    // working weight is not set the watch cannot work a load out, so it says "poids ?" (the owner found
    // "50% de ta charge" on a rest of no use for loading the bar).
    function summary(st as Dictionary) as String {
        var t = st["t"] as String;
        if (t.equals("w")) {
            return (st["n"] as String) + (st.hasKey("r") ? " x" + st["r"] : "");
        }
        if (t.equals("i")) {
            return (st.hasKey("ss") ? "Superset : " : "") + exNames(st, " + ");
        }
        if (t.equals("r")) {
            return w.exOf(st)["n"] + " " + glue(rampUnknown(st) ? "x" + st["r"] + ", poids ?" : rampLoad(st) + " x" + st["r"]);
        }
        var key = st["x"] as String;
        if (w.tryWeight(st) != null) {
            return (w.ex[key] as Dictionary)["n"] + " " + tryText(key, " " + target(w.ex[key] as Dictionary));
        }
        return setText(key);
    }

    // The step's load is missing: a working set or warm-up of an exercise whose working weight is not set.
    function loadMissing(st as Dictionary) as Boolean {
        var t = st["t"] as String;
        if (t.equals("r")) {
            return rampUnknown(st);
        }
        return t.equals("s") && loadText(st["x"] as String).equals("poids ?");
    }

    // A warm-up whose load cannot be worked out: it is a share of a working weight that is not set (start 0 = calibrate).
    function rampUnknown(st as Dictionary) as Boolean {
        var key = st["x"] as String;
        var wt = w.weightOf(key);
        return (st["f"] as Numeric).toFloat() != 0.0 && (wt == null || (wt == 0.0 && !w.isAdded(key)));
    }

    function rampPercent(st as Dictionary) as String {
        return Math.round((st["f"] as Numeric).toFloat() * 100).toNumber().toString() + "%";
    }

    function rampLoad(st as Dictionary) as String {
        var key = st["x"] as String;
        var wt = w.weightOf(key);
        var f = (st["f"] as Numeric).toFloat();
        if (f == 0.0) {
            return w.isAdded(key) ? w.weightLabel(key, 0.0) : "Poids du corps";
        }
        if (rampUnknown(st)) {
            return rampPercent(st) + " de ta charge";
        }
        var inc = w.incOf(key);
        var load = wt * f;
        if (inc > 0) {
            load = (load / inc).toNumber() * inc;  // round down to the equipment step
        }
        return w.weightLabel(key, load);
    }

    function exNames(st as Dictionary, sep as String) as String {
        var xs = st["xs"] as Array<String>;
        var s = "";
        for (var i = 0; i < xs.size(); i++) {
            s += (i > 0 ? sep : "") + ((w.ex[xs[i]] as Dictionary)["n"] as String);
        }
        return s;
    }

    function loadText(key as String) as String {
        var wt = w.weightOf(key);
        if (wt == null) {
            return "poids du corps";
        }
        if (wt == 0.0 && !w.isAdded(key)) {
            return "poids ?";
        }
        return w.weightLabel(key, wt);
    }

    // Warm-up set: its load, what that load is a share of (today's working weight), and the weight logged last time.
    function rampItems(st as Dictionary) as Array {
        var key = st["x"] as String;
        var grey = Graphics.COLOR_LT_GRAY;
        var items = [
            [Graphics.FONT_XTINY, Graphics.COLOR_ORANGE, label(st)],
            [Graphics.FONT_SMALL, Graphics.COLOR_WHITE, w.exOf(st)["n"]],
            [Graphics.FONT_MEDIUM, Graphics.COLOR_WHITE, rampLoad(st) + " x" + st["r"]]
        ];
        var wt = w.weightOf(key);
        if (wt == null) {
            return items;
        }
        var lt = loadText(key);
        if (lt.equals("poids ?")) {
            items.add([Graphics.FONT_XTINY, Graphics.COLOR_YELLOW, "Travail : " + lt]);
        } else if ((st["f"] as Numeric).toFloat() > 0.0 && wt > 0.0) {
            items.add([Graphics.FONT_XTINY, grey, rampPercent(st) + " de " + lt]);
        } else {
            items.add([Graphics.FONT_XTINY, grey, "Travail : " + lt]);
        }
        var last = w.lastWeightOf(key);
        if (last != null) {
            items.add([Graphics.FONT_XTINY, grey, "Derniere fois " + w.weightLabel(key, last)]);
        }
        return items;
    }

    // Block intro: list the exercises and loads so the gear can be set up first.
    function drawIntro(dc as Graphics.Dc, st as Dictionary) as Void {
        var xs = st["xs"] as Array<String>;
        var items = [[Graphics.FONT_XTINY, Graphics.COLOR_ORANGE, label(st)]];
        var offered = w.tryKeyOf(st["b"] as String);
        for (var i = 0; i < xs.size(); i++) {
            var e = w.ex[xs[i]] as Dictionary;
            var tries = offered != null && offered.equals(xs[i]);
            items.add([Graphics.FONT_TINY, tries ? Graphics.COLOR_GREEN : Graphics.COLOR_WHITE,
                (e["n"] as String) + " : " + (tries ? tryText(xs[i], "") : loadText(xs[i]))]);
        }
        items.add([Graphics.FONT_XTINY, Graphics.COLOR_BLUE, "Prepare le materiel"]);
        body(dc, items);
        footer(dc, "START go");
    }

    function drawStep(dc as Graphics.Dc, st as Dictionary) as Void {
        var t = st["t"] as String;
        var orange = Graphics.COLOR_ORANGE;
        var white = Graphics.COLOR_WHITE;

        if (t.equals("w")) {
            var amount = warmupAmount(st);
            if (drawing.use(st["n"] as String)) {
                drawWarmup(dc, st, amount, Graphics.FONT_MEDIUM, white, st.hasKey("d") ? "START chrono" : "START fait");
                return;
            }
            body(dc, [
                [Graphics.FONT_XTINY, orange, label(st)],
                [Graphics.FONT_SMALL, white, st["n"]],
                [Graphics.FONT_MEDIUM, white, amount]
            ]);
            footer(dc, st.hasKey("d") ? "START chrono" : "START fait");
            return;
        }

        if (t.equals("i")) {
            drawIntro(dc, st);
            return;
        }

        if (t.equals("r")) {
            body(dc, rampItems(st));
            footer(dc, weightedKey() != null ? "+/- charge" : "START fait");
            return;
        }

        // Working set.
        body(dc, setItems(st));
        footer(dc, w.weightOf(st["x"] as String) != null ? "+/- poids" : "START go");
    }

    function setItems(st as Dictionary) as Array {
        var e = w.exOf(st);
        var key = st["x"] as String;
        var white = Graphics.COLOR_WHITE;
        var grey = Graphics.COLOR_LT_GRAY;
        var target = e.hasKey("hold") ? Fmt.mmss(e["hold"] as Number) + " tenue" : e["lo"].toString() + "-" + e["hi"] + " reps";
        if (e.hasKey("ps")) {
            target += " /cote";
        }
        var title = setTitle(st);
        var items = [
            [Graphics.FONT_XTINY, title[0], title[1]],
            [Graphics.FONT_SMALL, white, legTwo ? e["n"] + (e.hasKey("hold") ? " : 2e cote" : " : 2e jambe") : e["n"]],
            [Graphics.FONT_MEDIUM, white, target]
        ];
        var wt = w.weightOf(key);
        var offered = w.tryWeight(st);
        if (wt != null) {
            var unknown = wt == 0.0 && !w.isAdded(key);
            items.add([Graphics.FONT_MEDIUM, unknown ? Graphics.COLOR_YELLOW : white,
                unknown ? "Poids ?" : w.weightLabel(key, offered != null ? offered : wt)]);
        }
        var hint = Store.getHint(key);
        var aim = w.aim(st);
        if (offered != null) {
            hint = "Essaie, ou BAS : " + shortLoad(key, wt as Float);
        } else if (hint == null && aim != null) {
            hint = st["rd"] == 2 && w.tried(key)
                ? "Retour a " + Fmt.kg(wt as Float) + ", vise " + aim
                : "Vise " + aim;
        }
        if (hint != null) {
            items.add([Graphics.FONT_XTINY, Graphics.COLOR_GREEN, hint]);
        }
        var meta = "";
        var last = Store.getLast(key);
        if (offered != null) {
            meta = "RIR 1";   // a try stops one rep short of failure, whatever the set's own margin
        } else {
            if (last != null && last.size() > 0) {
                meta = "Dernier";
                for (var i = 0; i < last.size(); i++) {
                    meta += " " + last[i];
                }
            }
            if (e.hasKey("rir")) {
                meta += (meta.length() > 0 ? " | " : "") + (isLastRound(st) ? "RIR " + e["rir"] : "RIR 2-3");
            }
        }
        if (meta.length() > 0) {
            items.add([Graphics.FONT_XTINY, grey, meta]);
        }
        return items;
    }

    function drawLog(dc as Graphics.Dc, st as Dictionary) as Void {
        body(dc, logItems(st));
        footer(dc, reps < 0 ? "+/- reps" : "START ok");
    }

    function logItems(st as Dictionary) as Array {
        var e = w.exOf(st);
        var key = st["x"] as String;
        var aim = w.aim(st);
        var s = aim != null ? "vise " + aim : "cible " + e["lo"] + "-" + e["hi"];
        var offered = w.tryWeight(st);
        var wt = offered != null ? offered : w.weightOf(key);
        if (wt != null) {
            s += " @ " + w.weightLabel(key, wt);
        }
        // Number fonts have no "?".
        var count = reps < 0
            ? [Graphics.FONT_LARGE, Graphics.COLOR_YELLOW, "?"]
            : [Graphics.FONT_NUMBER_HOT, aim != null && reps >= aim ? Graphics.COLOR_GREEN : Graphics.COLOR_WHITE, reps.toString()];
        return [
            [Graphics.FONT_XTINY, Graphics.COLOR_ORANGE, "Reps faites ?"],
            [Graphics.FONT_XTINY, Graphics.COLOR_WHITE, e["n"]],
            count,
            [Graphics.FONT_XTINY, Graphics.COLOR_LT_GRAY, s]
        ];
    }

    function drawArc(dc as Graphics.Dc, color as Graphics.ColorType) as Void {
        var cx = dc.getWidth() / 2;
        var cy = dc.getHeight() / 2;
        var r = cx - 6;
        dc.setPenWidth(8);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(cx, cy, r);
        var frac = totalS > 0 ? remainingS().toFloat() / totalS : 0.0;
        if (frac > 0.0) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            if (frac >= 0.999) {
                dc.drawCircle(cx, cy, r);
            } else {
                dc.drawArc(cx, cy, r, Graphics.ARC_CLOCKWISE, 90, 90 - (360 * frac).toNumber());
            }
        }
        dc.setPenWidth(1);
    }

    // A load never splits across lines: its spaces become no-break spaces (Fmt.wrap splits on " " only).
    function glue(t as String) as String {
        var out = "";
        for (var k = 0; k < t.length(); k++) {
            var c = t.substring(k, k + 1);
            out += c.equals(" ") ? "\u00A0" : c;
        }
        return out;
    }

    // What the rest before the block introduced at step `at` shows under REPOS, as [color, text]: that the
    // block just done is over, the next block (or that it ends the session), each exercise with its working
    // load, and the first warm-up weight under its exercise. Without a warm-up the first working set is what
    // the end of the rest opens, so its line carries the target.
    function previewLines(at as Number) as Array<Array> {
        var st = w.steps[at];
        var xs = st["xs"] as Array<String>;
        var out = [] as Array<Array>;
        var done = w.step();
        if ((done["t"] as String).equals("s")) {
            out.add([Graphics.COLOR_GREEN, done.hasKey("j") ? "Superset fini" : "Exercice fini"]);
        }
        out.add([Graphics.COLOR_ORANGE, w.inLastBlock(at) ? lastBlockTitle(st.hasKey("ss"), setsInBlock(at)) : label(st)]);
        var fi = shownAfter(at);
        var first = fi < w.steps.size() && (w.steps[fi]["t"] as String).equals("r") ? w.steps[fi] : null;
        var offered = w.tryKeyOf(st["b"] as String);
        for (var i = 0; i < xs.size(); i++) {
            var lt = loadText(xs[i]);
            var tries = offered != null && offered.equals(xs[i]);
            var name = (w.ex[xs[i]] as Dictionary)["n"] as String;
            var carries = i == 0 && first == null;
            var text = tries ? name + " " + tryText(xs[i], carries ? " " + target(w.ex[xs[i]] as Dictionary) : "")
                : carries ? setText(xs[i]) : name + " " + glue(lt);
            out.add([lt.equals("poids ?") ? Graphics.COLOR_YELLOW : tries ? Graphics.COLOR_GREEN : Graphics.COLOR_WHITE, text]);
            if (first != null && (first["x"] as String).equals(xs[i])) {
                out.add(rampUnknown(first)
                    ? [Graphics.COLOR_YELLOW, "Montee " + glue("x" + first["r"] + ", poids ?")]
                    : [Graphics.COLOR_GREEN, "Montee " + glue(rampLoad(first) + " x" + first["r"])]);
            }
        }
        return out;
    }

    function restPreviewItems(at as Number) as Array {
        var items = [[Graphics.FONT_LARGE, Graphics.COLOR_BLUE, "REPOS " + Fmt.mmss(remainingS())]];
        var lines = previewLines(at);
        for (var i = 0; i < lines.size(); i++) {
            items.add([Graphics.FONT_XTINY, lines[i][0], lines[i][1]]);
        }
        return items;
    }

    // The preview as drawn: when even the space under the clock cannot hold it, the block-end line goes.
    function shownPreviewItems(dc as Graphics.Dc, at as Number) as Array {
        var items = restPreviewItems(at);
        if ((w.step()["t"] as String).equals("s") && !fitsUnderClock(dc, items)) {
            items.remove(items[1]);
        }
        return items;
    }

    function fitsUnderClock(dc as Graphics.Dc, items as Array) as Boolean {
        return Fmt.fits(dc, items, 22 + dc.getFontHeight(Graphics.FONT_XTINY), dc.getHeight() - 50, 10);
    }

    // The "+/- 15 s" hint is dropped when a rest's list (a swap, or a long name with its load, can lengthen it)
    // would not fit above it at full size: the list takes its space rather than shrink the countdown. The 10 px
    // slack is for the blank padding in font boxes, which touches no glyph.
    function fitsAboveHint(dc as Graphics.Dc, items as Array) as Boolean {
        var fh = dc.getFontHeight(Graphics.FONT_XTINY);
        var bottom = dc.getHeight() - 50 - fh;
        var l = Fmt.layout(dc, items, 30 + fh, bottom);
        // items[0] is the countdown of a block preview, the one font of these lists that shrinks.
        return (l[3] as Number) <= bottom - (30 + fh) + 10 && (l[0] as Array<Number>)[0] == (items[0] as Array)[0];
    }

    function drawRestList(dc as Graphics.Dc, items as Array) as Void {
        if (fitsAboveHint(dc, items)) {
            body(dc, items);
            footer(dc, "+/- 15 s");
        } else {
            Fmt.stack(dc, items, 22 + dc.getFontHeight(Graphics.FONT_XTINY), dc.getHeight() - 50);   // starts just under the clock text
        }
    }

    function drawRest(dc as Graphics.Dc) as Void {
        drawArc(dc, Graphics.COLOR_BLUE);
        var at = introAfterRest();
        drawRestList(dc, at >= 0 ? shownPreviewItems(dc, at) : restItems());
    }

    // A rest that previews no block: REPOS, the countdown, then what comes next under a title that says
    // whether it is a last set (see nextTitle). During the Bulgarian's pause the set on screen is not done yet.
    function restItems() as Array {
        var items = [
            [Graphics.FONT_XTINY, Graphics.COLOR_BLUE, "REPOS"],
            [Graphics.FONT_NUMBER_HOT, Graphics.COLOR_WHITE, Fmt.mmss(remainingS())]
        ];
        var i = legPause ? w.idx : shownAfter(w.idx);
        if (i >= w.steps.size()) {
            return items;
        }
        var next = w.steps[i];
        var title = nextTitle(i);
        items.add([Graphics.FONT_XTINY, title[0], title[1]]);
        if (legPause) {
            items.add([Graphics.FONT_XTINY, Graphics.COLOR_WHITE, w.exOf(next)["n"] + " : " + glue("2e jambe " + target(w.exOf(next)))]);
        } else {
            var color = loadMissing(next) ? Graphics.COLOR_YELLOW
                : w.tryWeight(next) != null ? Graphics.COLOR_GREEN : Graphics.COLOR_WHITE;
            items.add([Graphics.FONT_XTINY, color, summary(next)]);
        }
        return items;
    }

    function drawTimer(dc as Graphics.Dc, st as Dictionary) as Void {
        drawArc(dc, Graphics.COLOR_GREEN);
        if ((st["t"] as String).equals("w") && drawing.use(st["n"] as String)) {
            // A number font has no letters: the side goes in the hint line.
            drawWarmup(dc, st, Fmt.mmss(remainingS()), Graphics.FONT_NUMBER_MILD, Graphics.COLOR_GREEN,
                       st.hasKey("ps") ? "/cote - START" : "START stop");
            return;
        }
        var name = (st["t"] as String).equals("s") ? w.exOf(st)["n"] as String : st["n"] as String;
        body(dc, [
            [Graphics.FONT_SMALL, Graphics.COLOR_WHITE, name],
            [Graphics.FONT_NUMBER_HOT, Graphics.COLOR_GREEN, Fmt.mmss(remainingS())]
        ]);
        footer(dc, "START stop");
    }

    // A warm-up step or its timer with a drawing: the name, the drawing, the reps or time, then the round and hint.
    function drawWarmup(dc as Graphics.Dc, st as Dictionary, amount as String, font as Graphics.FontType,
                        color as Graphics.ColorType, hint as String) as Void {
        var cx = dc.getWidth() / 2;
        var top = 22 + dc.getFontHeight(Graphics.FONT_XTINY);
        var nameBottom = drawName(dc, st["n"] as String, top, dc.getWidth() * 2 / 3);

        var footerTop = dc.getHeight() - 45 - dc.getFontHeight(Graphics.FONT_XTINY);
        var amountTop = footerTop - dc.getFontHeight(font);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, amountTop, font, amount, Graphics.TEXT_JUSTIFY_CENTER);

        // "Echauffement 1/2" carries the round; "Echauffement specifique" has none.
        var lbl = st["lbl"] as String;
        var slash = lbl.find("/");
        footer(dc, slash == null ? hint : lbl.substring(slash - 1, lbl.length()) + " - " + hint);

        drawing.draw(dc, nameBottom, amountTop);
    }

    function drawDone(dc as Graphics.Dc) as Void {
        body(dc, [
            [Graphics.FONT_SMALL, Graphics.COLOR_GREEN, "Seance terminee"],
            [Graphics.FONT_MEDIUM, Graphics.COLOR_WHITE, Fmt.mmss(w.elapsedS())],
            [Graphics.FONT_XTINY, Graphics.COLOR_LT_GRAY, w.logged.size().toString() + " series"]
        ]);
        footer(dc, "START enregistrer");
    }
}

class WorkoutDelegate extends WatchUi.BehaviorDelegate {
    var view as WorkoutView;

    function initialize(v as WorkoutView) {
        BehaviorDelegate.initialize();
        view = v;
    }

    function onSelect() as Boolean {
        view.select();
        return true;
    }

    function onPreviousPage() as Boolean {
        view.adjust(1);
        return true;
    }

    function onNextPage() as Boolean {
        view.adjust(-1);
        return true;
    }

    // Hold UP: weight picker on a weighted working set.
    function onMenu() as Boolean {
        var key = view.weightedKey();
        if (key != null) {
            pushWeightPicker(view, key);
        }
        return true;
    }

    // BACK never leaves the workout by accident: it opens the pause menu.
    function onBack() as Boolean {
        var menu = new WatchUi.Menu2({:title => "Pause"});
        menu.addItem(new WatchUi.MenuItem("Reprendre", null, :resume, {}));
        if (view.swappable().size() > 0) {
            menu.addItem(new WatchUi.MenuItem("Changer d'exercice", "machine prise", :swap, {}));
        }
        if (view.movements().size() > 0) {
            menu.addItem(new WatchUi.MenuItem("Voir le mouvement", null, :movement, {}));
        }
        if (view.mode != MODE_DONE) {
            menu.addItem(new WatchUi.MenuItem("Passer l'etape", null, :skipStep, {}));
            menu.addItem(new WatchUi.MenuItem("Passer le bloc", null, :skipBlock, {}));
        }
        menu.addItem(new WatchUi.MenuItem("Terminer et sauver", null, :save, {}));
        menu.addItem(new WatchUi.MenuItem("Abandonner", "rien n'est sauve", :discard, {}));
        WatchUi.pushView(menu, new PauseMenuDelegate(view), WatchUi.SLIDE_UP);
        return true;
    }
}

class PauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view as WorkoutView;

    function initialize(v as WorkoutView) {
        Menu2InputDelegate.initialize();
        view = v;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :swap) {
            pushSwapMenu(view, null, 1);   // stays under the swap menu; it pops this one too
            return;
        }
        if (id == :movement) {
            openMovement(view);
            return;
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :skipStep) {
            view.skipStep();
        } else if (id == :skipBlock) {
            view.skipBlock();
        } else if (id == :save) {
            view.finish(true);
        } else if (id == :discard) {
            view.finish(false);
        }
    }
}

// Swap flow, on top of the pause menu: pick the exercise (only when a block intro lists
// several), then pick what to do instead. `pops` = menus to close once the swap is made.
function pushSwapMenu(view as WorkoutView, from as String?, pops as Number) as Void {
    var menu = new WatchUi.Menu2({:title => from == null ? "Quel exercice ?" : "Remplacer par"});
    var w = view.w;
    var keys = from == null ? view.swappable() : w.alternativesOf(from);
    if (from == null && keys.size() == 1) {
        from = keys[0];
        keys = w.alternativesOf(from);
    }
    for (var i = 0; i < keys.size(); i++) {
        var k = keys[i];
        var planned = from != null && w.originOf(k).equals(k);
        menu.addItem(new WatchUi.MenuItem((w.ex[k] as Dictionary)["n"] as String, planned ? "exercice prevu" : null, k, {}));
    }
    WatchUi.pushView(menu, new SwapMenuDelegate(view, from, pops), WatchUi.SLIDE_LEFT);
}

class SwapMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view as WorkoutView;
    var from as String?;
    var pops as Number;

    function initialize(v as WorkoutView, f as String?, p as Number) {
        Menu2InputDelegate.initialize();
        view = v;
        from = f;
        pops = p;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var key = item.getId() as String;
        var src = from;
        if (src == null) {
            pushSwapMenu(view, key, pops + 1);
            return;
        }
        for (var i = 0; i < pops; i++) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        view.swap(src, key);
    }
}
