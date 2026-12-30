import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Passes the server address and tokens from the cable-installed app to its private Store beta, on the watch
// itself: the package sent to Garmin is built with none. The watch asks before it leaves for the other app.
module Handoff {
    const KEYS = [Config.SERVER_URL, Config.WATCH_TOKEN, Config.ACCESS_ID, Config.ACCESS_SECRET];

    // The address the watch opens an installed app by, from its 32-character app id.
    function address(appId as String) as String {
        return "manifest-id://" + appId.substring(0, 8) + "-" + appId.substring(8, 12) + "-" + appId.substring(12, 16) + "-"
            + appId.substring(16, 20) + "-" + appId.substring(20, 32);
    }

    function values() as Dictionary {
        var out = {} as Dictionary;
        for (var i = 0; i < KEYS.size(); i++) {
            out[KEYS[i]] = Config.get(KEYS[i]);
        }
        return out;
    }

    function send() as Void {
        if (ProgramIndex.BETA_APP_ID.length() != 32 || !Config.ready()) {
            return;
        }
        try {
            System.exitTo(new System.Intent(address(ProgramIndex.BETA_APP_ID), values()));
        } catch (e instanceof System.AppNotInstalledException) {
            if (WatchUi has :showToast) {
                WatchUi.showToast("Beta non installee", {});
            }
        }
    }

    // At app start: keeps what another app passed, in this app's own storage. Only a build without values of its
    // own takes them, so the cable-installed app cannot be pointed at another server this way.
    function receive(args as Dictionary?) as Void {
        if (args == null || Config.compiled(Config.SERVER_URL).length() > 0 || Config.compiled(Config.WATCH_TOKEN).length() > 0) {
            return;
        }
        var url = args[Config.SERVER_URL];
        var token = args[Config.WATCH_TOKEN];
        if (!(url instanceof String) || (url as String).find("https://") != 0
                || !(token instanceof String) || (token as String).length() == 0) {
            return;
        }
        var kept = {} as Dictionary;
        for (var i = 0; i < KEYS.size(); i++) {
            if (args[KEYS[i]] instanceof String) {
                kept[KEYS[i]] = args[KEYS[i]];
            }
        }
        Application.Storage.setValue("cfg", kept);
    }
}
