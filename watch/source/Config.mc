import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;

// Test hook: values that take precedence over the settings (the settings themselves are never written).
var gConfigOverride as Dictionary? = null;
// Test hook: built-in values that stand in for labDefault / privateDefault (only read when the saved setting is empty).
var gBuiltInOverride as Dictionary? = null;

// Connect IQ app settings (resources/settings/settings.xml): where the server is and how to reach it.
// A beta build has no built-in values: it uses those the cable-installed app handed over (Handoff).
// Empty server URL or watch token = no synchronisation, the watch keeps running its built-in program.
// Tokens are only ever read here and put in request headers: never logged, never shown on screen.
module Config {
    const SERVER_URL = "serverUrl";
    const WATCH_TOKEN = "watchToken";
    const ACCESS_ID = "cfAccessId";
    const ACCESS_SECRET = "cfAccessSecret";

    function get(key as String) as String {
        var o = gConfigOverride;
        var v = null;
        if (o != null && o.hasKey(key)) {
            v = o[key];
        } else {
            try {
                v = Application.Properties.getValue(key);
            } catch (e) {
                v = null;
            }
        }
        var s = v instanceof String ? Fmt.trim(v as String) : "";
        return s.length() > 0 ? s : builtIn(key);
    }

    // The value used when the saved setting is empty: an app whose settings were saved empty by an earlier install
    // still syncs with the built-in value of this build.
    function builtIn(key as String) as String {
        var handed = Application.Storage.getValue("cfg");
        if (handed instanceof Dictionary && (handed as Dictionary)[key] instanceof String) {
            return (handed as Dictionary)[key] as String;
        }
        return compiled(key);
    }

    // The value compiled into this build, "" when it has none.
    function compiled(key as String) as String {
        var b = gBuiltInOverride;
        if (b != null && b.hasKey(key)) {
            return b[key] as String;
        }
        return labDefault(key);
    }

    // Server URL without trailing slashes, so that paths can be appended.
    function baseUrl() as String {
        var u = get(SERVER_URL);
        while (u.length() > 0 && u.substring(u.length() - 1, u.length()).equals("/")) {
            u = u.substring(0, u.length() - 1) as String;
        }
        return u;
    }

    function ready() as Boolean {
        return baseUrl().length() > 0 && get(WATCH_TOKEN).length() > 0;
    }

    // Headers of every request: the watch's bearer token and, when set, the Cloudflare Access service token.
    function headers(post as Boolean) as Dictionary<String, String or Number> {
        var h = {"Authorization" => "Bearer " + get(WATCH_TOKEN), "Accept" => "application/json"} as Dictionary<String, String or Number>;
        if (post) {
            h["Content-Type"] = Communications.REQUEST_CONTENT_TYPE_JSON;
            // The server keeps the beta's copies of the loads apart from the cable-installed app's.
            if (Beta.version() > 0) {
                h["X-Wtfo-App"] = "beta";
            }
        }
        var id = get(ACCESS_ID);
        if (id.length() > 0) {
            h["CF-Access-Client-Id"] = id;
        }
        var secret = get(ACCESS_SECRET);
        if (secret.length() > 0) {
            h["CF-Access-Client-Secret"] = secret;
        }
        return h;
    }
}

// Real builds have no default: the settings are the only source.
(:nolab)
function labDefault(key as String) as String {
    return privateDefault(key);
}

// `mise run lab` build only: points the simulator at `wrangler dev` (throwaway e2e token of backend/e2e.sh).
(:lab)
function labDefault(key as String) as String {
    if (key.equals(Config.SERVER_URL)) { return "http://127.0.0.1:8787"; }
    if (key.equals(Config.WATCH_TOKEN)) { return "e2e-watch"; }
    if (key.equals(Config.ACCESS_ID)) { return "lab-access-id"; }
    if (key.equals(Config.ACCESS_SECRET)) { return "lab-access-secret"; }
    return "";
}
