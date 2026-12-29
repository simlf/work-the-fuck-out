import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// The run's whole note, shown before the hand-over to Run: the workout file keeps only the start of it, so this is
// where the sentence on when to stop is read. START turns the pages, and hands the run over from the last one only.
class RunNoteView extends WatchUi.View {
    var date as String;
    var title as String;
    var detail as String;
    var note as String;
    var shown;                     // the day's updated_at when this note was read
    var page as Number = 0;
    var lines as Array<String> = [] as Array<String>;
    var pages as Number = 0;       // 0 until drawn: nothing is handed over before the note was on screen
    var perPage as Number = 1;
    var refused as Boolean = false;
    var headLines as Array<String> = [] as Array<String>;   // title and target as last drawn
    var footer as String = "";     // the bottom line as last drawn

    function initialize(day as String, run as Dictionary) {
        View.initialize();
        date = day;
        shown = Today.updatedAt(day);
        var d = Today.describe(run);
        title = d[0];
        detail = d[1];
        note = oneLine(run["o"] as String);
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var cx = dc.getWidth() / 2;
        var font = Graphics.FONT_XTINY;
        var fh = dc.getFontHeight(font);
        var y = 56;   // higher, the round screen cuts the title's ends
        var head = [[Graphics.COLOR_GREEN, title], [Graphics.COLOR_LT_GRAY, detail]];
        headLines = [] as Array<String>;
        for (var i = 0; i < head.size(); i++) {
            // the round screen is narrow this high up: a long title or target takes a second line
            var wrapped = split(Fmt.wrap(dc, head[i][1] as String, font, dc.getWidth() * (i == 0 ? 14 : 15) / 20));
            dc.setColor(head[i][0] as Graphics.ColorType, Graphics.COLOR_TRANSPARENT);
            for (var k = 0; k < wrapped.size(); k++) {
                dc.drawText(cx, y, font, wrapped[k], Graphics.TEXT_JUSTIFY_CENTER);
                headLines.add(wrapped[k]);
                y += fh;
            }
        }
        var bottom = dc.getHeight() - 24 - fh;
        layoutPages(split(Fmt.wrap(dc, note, font, dc.getWidth() * 3 / 4)), (bottom - y) / fh);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var body = pageLines();
        var top = y + (bottom - y - body.size() * fh) / 2;
        for (var i = 0; i < body.size(); i++) {
            dc.drawText(cx, top + i * fh, font, body[i], Graphics.TEXT_JUSTIFY_CENTER);
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var why = RunFile.same(shown, Today.updatedAt(date)) ? "Envoi refuse" : "Course modifiee";
        footer = refused ? why : (page < pages - 1 ? "START suite " + (page + 1).toString() + "/" + pages.toString() : "START Course");
        dc.drawText(cx, bottom, font, footer, Graphics.TEXT_JUSTIFY_CENTER);
    }

    // Pages are evened out, so that the last one does not strand the end of the closing sentence on its own.
    function layoutPages(all as Array<String>, fit as Number) as Void {
        lines = all;
        var most = fit > 0 ? fit : 1;
        pages = (lines.size() + most - 1) / most;
        if (pages < 1) {
            pages = 1;
        }
        perPage = (lines.size() + pages - 1) / pages;
        if (page >= pages) {
            page = pages - 1;
        }
    }

    function pageLines() as Array<String> {
        var from = page * perPage;
        var to = from + perPage;
        return lines.slice(from < lines.size() ? from : lines.size(), to < lines.size() ? to : lines.size()) as Array<String>;
    }

    function turn(by as Number) as Void {
        var to = page + by;
        if (to >= 0 && to < pages) {
            page = to;
            WatchUi.requestUpdate();
        }
    }

    function select() as Void {
        if (pages == 0) {
            return;
        }
        if (page < pages - 1) {
            turn(1);
            return;
        }
        refused = !RunFile.handOver(date, shown);
        WatchUi.requestUpdate();
    }

    // Line breaks and tabs of a note would throw the page count off.
    function oneLine(s as String) as String {
        var out = "";
        for (var i = 0; i < s.length(); i++) {
            var c = s.substring(i, i + 1);
            out += Fmt.isBlank(c) ? " " : c as String;
        }
        return out;
    }

    function split(text as String) as Array<String> {
        var out = [] as Array<String>;
        var rest = text;
        var at = rest.find("\n");
        while (at != null) {
            out.add(rest.substring(0, at) as String);
            rest = rest.substring(at + 1, rest.length()) as String;
            at = rest.find("\n");
        }
        if (rest.length() > 0) {
            out.add(rest);
        }
        return out;
    }
}

class RunNoteDelegate extends WatchUi.BehaviorDelegate {
    var view as RunNoteView;

    function initialize(v as RunNoteView) {
        BehaviorDelegate.initialize();
        view = v;
    }

    function onSelect() as Boolean {
        view.select();
        return true;
    }

    function onNextPage() as Boolean {
        view.turn(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        view.turn(-1);
        return true;
    }
}
