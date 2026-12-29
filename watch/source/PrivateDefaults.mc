import Toybox.Lang;

// Built-in values of the four settings, used when the saved setting is empty (Config.get). This tracked file keeps
// every value empty: tools/private_watch.py stage replaces it, in its copy under build/ only, with the values from
// the git-ignored secrets/watch.env. The public build therefore carries no server address or token.
function privateDefault(key as String) as String {
    return "";
}
