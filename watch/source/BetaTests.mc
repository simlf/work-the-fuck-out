import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// Intent (the beta trial): after the beta empties its own memory all loads come back, its first start offline shows
// the waiting message, and the current app is never reset. FakeNet and the helpers are those of SyncTests.mc.

(:test)
function testOnlyTheBetaCanEmptyItsMemory(logger as Test.Logger) as Boolean {
    setUpStore();
    benchSession();
    Beta.empty();                            // the cable-installed app: version 0
    Test.assertEqual(Store.historyCount(), 1);
    gBetaOverride = 1;
    Beta.empty();
    Test.assertEqual(Store.historyCount(), 0);
    Loads.detect();
    Test.assert(Loads.pending());            // so the next start takes the loads back
    gBetaOverride = null;
    return true;
}

(:test)
function testABetaWithNoAccessYetSaysItsLoadsAreStillToBeFetched(logger as Test.Logger) as Boolean {
    setUpStore();
    Loads.detect();
    Test.assert(loadsLine() == null);        // any other build has nothing to wait for without a server
    Test.assert(!loadsMissing());
    gBetaOverride = 1;
    Test.assertEqual((loadsLine() as Array)[1], "Charges a recuperer");
    Test.assert(loadsMissing());             // and a session asks before starting on the start loads
    gBetaOverride = null;
    return true;
}
