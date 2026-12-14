import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;
import Toybox.Time.Gregorian;

module Fmt {
    function kg(v as Float) as String {
        var tenths = Math.round(v * 10).toNumber();
        if (tenths % 10 == 0) {
            return (tenths / 10).toString();
        }
        return v.format("%.1f");
    }

    function mmss(s as Number) as String {
        if (s < 0) {
            s = 0;
        }
        return (s / 60).toString() + ":" + (s % 60).format("%02d");
    }

    // Distance in metres as "7 km" or "7.5 km".
    function km(m as Number) as String {
        if (m % 1000 == 0) {
            return (m / 1000).toString() + " km";
        }
        return (m / 1000.0).format("%.1f") + " km";
    }

    // Spaces, tabs and line breaks pasted around a setting do not belong to it.
    function trim(s as String) as String {
        var from = 0;
        var to = s.length();
        while (from < to && isBlank(s.substring(from, from + 1))) {
            from += 1;
        }
        while (to > from && isBlank(s.substring(to - 1, to))) {
            to -= 1;
        }
        return s.substring(from, to) as String;
    }

    function isBlank(c as String?) as Boolean {
        return c != null && (c.equals(" ") || c.equals("\n") || c.equals("\r") || c.equals("\t"));
    }

    // The watch's local calendar date as YYYY-MM-DD (what GET /v1/today expects).
    function localDate() as String {
        var t = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return t.year.format("%04d") + "-" + t.month.format("%02d") + "-" + t.day.format("%02d");
    }

    // Greedy word wrap, returned as one string with newlines (drawText handles them).
    function wrap(dc as Graphics.Dc, text as String, font as Graphics.FontType, maxW as Number) as String {
        var out = "";
        var line = "";
        var rest = text;
        while (rest.length() > 0) {
            var sp = rest.find(" ");
            var word = sp == null ? rest : rest.substring(0, sp);
            rest = sp == null ? "" : rest.substring(sp + 1, rest.length());
            if (word == null) {
                continue;
            }
            var cand = line.length() == 0 ? word : line + " " + word;
            if (line.length() == 0 || dc.getTextWidthInPixels(cand, font) <= maxW) {
                line = cand;
            } else {
                out = out.length() == 0 ? line : out + "\n" + line;
                line = word;
            }
        }
        if (line.length() > 0) {
            out = out.length() == 0 ? line : out + "\n" + line;
        }
        return out;
    }

    // Lays out [font, color, text] items as a column in [top, bottom]: wraps each text to the screen
    // width and, if the column does not fit, shrinks text fonts one size at a time (number fonts are
    // left alone). Returns [fonts, texts, heights, total height].
    function layout(dc as Graphics.Dc, items as Array, top as Number, bottom as Number) as Array {
        var maxW = dc.getWidth() * 3 / 4;
        var fonts = [] as Array<Number>;
        for (var i = 0; i < items.size(); i++) {
            fonts.add((items[i] as Array)[0] as Number);
        }
        var texts = [] as Array<String>;
        var heights = [] as Array<Number>;
        var total = 0;
        for (var pass = 0; pass < 4; pass++) {
            texts = [] as Array<String>;
            heights = [] as Array<Number>;
            total = 0;
            for (var i = 0; i < items.size(); i++) {
                var font = fonts[i] as Graphics.FontType;
                var s = wrap(dc, (items[i] as Array)[2].toString(), font, maxW);
                var lines = 1;
                for (var k = 0; k < s.length(); k++) {
                    if (s.substring(k, k + 1).equals("\n")) {
                        lines += 1;
                    }
                }
                var h = lines * dc.getFontHeight(font);
                texts.add(s);
                heights.add(h);
                total += h;
            }
            if (total <= bottom - top) {
                break;
            }
            for (var i = 0; i < fonts.size(); i++) {
                if (fonts[i] > Graphics.FONT_XTINY && fonts[i] <= Graphics.FONT_LARGE) {
                    fonts[i] = fonts[i] - 1;
                }
            }
        }
        return [fonts, texts, heights, total];
    }

    // True when the column fits in [top, bottom] after shrinking text fonts as far as stack() does.
    // `slack` px of overrun are accepted: font boxes carry blank padding above and below their glyphs.
    function fits(dc as Graphics.Dc, items as Array, top as Number, bottom as Number, slack as Number) as Boolean {
        return (layout(dc, items, top, bottom)[3] as Number) <= bottom - top + slack;
    }

    // Draw the items as a centred column between top and bottom (see layout). Never guess y.
    function stack(dc as Graphics.Dc, items as Array, top as Number, bottom as Number) as Void {
        var l = layout(dc, items, top, bottom);
        var fonts = l[0] as Array<Number>;
        var texts = l[1] as Array<String>;
        var heights = l[2] as Array<Number>;
        var total = l[3] as Number;
        trace("stack " + items.size().toString() + " rows, " + total.toString() + " of " + (bottom - top).toString() + " px");
        var y = top + (bottom - top - total) / 2;
        if (y < top) {
            y = top;
        }
        var cx = dc.getWidth() / 2;
        for (var i = 0; i < items.size(); i++) {
            dc.setColor((items[i] as Array)[1] as Graphics.ColorType, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, y, fonts[i] as Graphics.FontType, texts[i], Graphics.TEXT_JUSTIFY_CENTER);
            y += heights[i];
        }
    }
}
