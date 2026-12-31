import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// What only the private Store beta does (`mise run beta`): it shows its version, so that an update that arrived by
// itself can be seen, and can empty its own memory, to prove that the loads come back from the server.

// Test hook: stands in for the version compiled into the build.
var gBetaOverride as Number? = null;

module Beta {
    // 0 in every other build, the cable-installed app included.
    function version() as Number {
        var o = gBetaOverride;
        return o != null ? o : ProgramIndex.BETA_VERSION;
    }

    // What emptying costs, under the confirmation's "Vider".
    function loss() as String {
        var unsent = Store.pending().size();
        if (unsent == 0) {
            return "efface sa memoire";
        }
        return unsent == 1 ? "1 seance perdue" : unsent.toString() + " seances perdues";
    }

    // Erases this app's storage: loads, history, plan and the access handed over. The check is here, not only on the
    // menu entry: the cable-installed app's store holds history that exists nowhere else.
    function empty() as Void {
        if (version() > 0) {
            Application.Storage.clearValues();
        }
    }
}

class EmptyBetaDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        if (item.getId() == :empty) {
            Beta.empty();
            System.exit();   // the next start is that of an empty app
        }
    }
}
