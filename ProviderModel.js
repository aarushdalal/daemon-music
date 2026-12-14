// Pure helpers shared by the panel, bar widget, and Node tests.
var PROVIDERS = ["spotify", "sonora"];
var EXACT_BUS = {
  spotify: "org.mpris.MediaPlayer2.spotify",
  sonora: "org.mpris.MediaPlayer2.sonora"
};

function findPlayer(players, key) {
  if (!key || !Array.isArray(players)) return null;
  for (var i = 0; i < players.length; i++)
    if (players[i] && String(players[i].dbusName || "") === key) return players[i];
  return null;
}

function compatiblePlayer(provider, player) {
  if (!player) return false;
  var expected = EXACT_BUS[provider];
  if (!expected) return false;
  return String(player.dbusName || "") === expected;
}

function providerForBus(dbusName) {
  var name = String(dbusName || "");
  if (name === EXACT_BUS.spotify) return "spotify";
  if (name === EXACT_BUS.sonora) return "sonora";
  return "";
}

function boundPlayer(players, key, provider) {
  var candidate = findPlayer(players, key);
  return compatiblePlayer(provider, candidate) ? candidate : null;
}

function autoBoundPlayer(players, bindings, provider) {
  var bound = boundPlayer(players, bindings && bindings[provider], provider);
  if (bound) return bound;
  var expected = EXACT_BUS[provider];
  return expected ? findPlayer(players, expected) : null;
}

function validBindings(input) {
  var output = {};
  PROVIDERS.forEach(function(provider) {
    var value = input && input[provider];
    if (typeof value === "string" && value === EXACT_BUS[provider])
      output[provider] = value;
  });
  return output;
}

function validProvider(value) {
  return PROVIDERS.indexOf(value) !== -1 ? value : "spotify";
}

function filtered(items, query) {
  var needle = String(query || "").trim().toLowerCase();
  if (!Array.isArray(items)) return [];
  return items.filter(function(item) {
    if (!item) return false;
    if (!needle) return true;
    var artists = Array.isArray(item.artists) ? item.artists.join(" ") : (item.artist || item.by || "");
    var haystack = [item.name || item.title || "", artists, item.album || "", item.kind || ""].join(" ").toLowerCase();
    return haystack.indexOf(needle) !== -1;
  });
}

function itemTitle(item) {
  return String(item && (item.title || item.name) || "Untitled");
}

function itemDetail(item) {
  if (!item) return "";
  var artist = item.artist;
  if (Array.isArray(item.artists) && item.artists.length > 0)
    artist = item.artists.map(function(a) { return typeof a === "string" ? a : a.name || ""; }).filter(Boolean).join(", ");
  if (!artist && item.by) artist = item.by;
  var album = item.album ? String(item.album) : "";
  if (artist && album && item.kind !== "album") return String(artist) + " · " + album;
  return String(artist || album || item.description || "");
}

function duration(value) {
  var seconds = Math.max(0, Math.floor(Number(value) || 0));
  return Math.floor(seconds / 60) + ":" + (seconds % 60 < 10 ? "0" : "") + seconds % 60;
}

function safeArt(value, sonoraCacheDir) {
  var url = String(value || "").trim();
  if (!url || /[\x00-\x20]/.test(url)) return "";
  if (/^https:\/\/[^\x00-\x20]+$/i.test(url)) return url;
  if (sonoraCacheDir && url.indexOf("file://") === 0) {
    var prefix = "file://" + String(sonoraCacheDir).replace(/\/+$/, "") + "/";
    if (url.indexOf(prefix) === 0 && url.indexOf("..") === -1) return url;
  }
  return "";
}

if (typeof module !== "undefined") {
  module.exports = {
    PROVIDERS: PROVIDERS,
    EXACT_BUS: EXACT_BUS,
    findPlayer: findPlayer,
    compatiblePlayer: compatiblePlayer,
    providerForBus: providerForBus,
    boundPlayer: boundPlayer,
    autoBoundPlayer: autoBoundPlayer,
    validBindings: validBindings,
    validProvider: validProvider,
    filtered: filtered,
    itemTitle: itemTitle,
    itemDetail: itemDetail,
    duration: duration,
    safeArt: safeArt
  };
}
