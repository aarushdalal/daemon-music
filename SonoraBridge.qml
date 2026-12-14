import QtQuick
import Quickshell
import Quickshell.Io

Item {
  id: root

  property bool active: false
  property bool installed: true
  property bool connected: false
  property string connectionStatus: "Sonora not connected"
  property string lastError: ""
  property bool busy: false
  property var current: null
  property var providers: []
  property var queueData: ({ previous: [], current: null, upcoming: [], truncated: false })
  property var queueItems: []
  property var searchResults: []
  property var lyricsData: ({ state: "idle", source: "", instrumental: false, synced: false, current: null, next: null, lines: [], truncated: false })
  property bool muted: false
  property int serial: 0
  property var pending: ({})
  property var latest: ({})

  readonly property string scriptPath: decodeURIComponent(String(Qt.resolvedUrl("backend/sonora_bridge.py")).replace(/^file:\/\//, ""))
  readonly property bool liked: !!(current && current.liked)
  readonly property string activeProviderSlug: {
    if (current && current.provider) return String(current.provider);
    if (Array.isArray(providers)) {
      for (var i = 0; i < providers.length; i++) {
        if (providers[i] && providers[i].current) return String(providers[i].slug || "");
      }
    }
    return "";
  }
  readonly property string originLabel: {
    if (!current || !current.origin) return "";
    var o = current.origin;
    var kind = o.kind ? String(o.kind) : "";
    var name = o.name ? String(o.name) : "";
    if (name && kind) return kind + " · " + name;
    return name || kind;
  }

  function reset() {
    connected = false;
    busy = false;
    pending = ({});
    latest = ({});
    current = null;
    providers = [];
    queueData = ({ previous: [], current: null, upcoming: [], truncated: false });
    queueItems = [];
    searchResults = [];
    lyricsData = ({ state: "idle", source: "", instrumental: false, synced: false, current: null, next: null, lines: [], truncated: false });
  }

  function flattenQueue(data) {
    if (!data) return [];
    var out = [];
    var upcoming = Array.isArray(data.upcoming) ? data.upcoming : [];
    for (var i = 0; i < upcoming.length; i++) out.push(upcoming[i]);
    return out;
  }

  function friendlyError(code) {
    if (code === "sonora_not_installed") return "Sonora CLI was not found on this system.";
    if (code === "sonora_not_running") return "Sonora is not running. Click Launch Sonora to start it.";
    if (code === "no_account") return "That Sonora provider has no signed-in account yet.";
    if (code === "nothing_found") return "No matching local track was found.";
    if (code === "wrong_provider") return "That link belongs to a different provider than the active one.";
    if (code === "provider_timeout") return "Sonora request timed out.";
    if (code === "invalid_query") return "Enter a valid search query.";
    return "Sonora could not complete that request.";
  }

  function request(operation, argumentsObject) {
    if (!active || !worker.running) {
      lastError = "Sonora bridge is inactive.";
      return "";
    }
    if (Object.keys(pending).length >= 8) {
      lastError = "Sonora relay busy; wait for pending requests.";
      return "";
    }
    var identifier = String(++serial);
    var next = Object.assign({}, pending);
    next[identifier] = { op: operation, started: Date.now() };
    var last = Object.assign({}, latest);
    last[operation] = identifier;
    latest = last;
    pending = next;
    busy = true;
    worker.write(JSON.stringify({ id: identifier, op: operation, args: argumentsObject || {} }) + "\n");
    return identifier;
  }

  function receive(line) {
    if (line.length > 524288) {
      pending = ({});
      busy = false;
      lastError = "Sonora response exceeded size limit.";
      return;
    }
    try {
      var value = JSON.parse(line);
      if (value.event === "status") {
        installed = value.installed !== false;
        connected = value.connected === true;
        connectionStatus = String(value.connectionStatus || "Unavailable").slice(0, 160);
        current = value.current || null;
        providers = Array.isArray(value.providers) ? value.providers : [];
        if (!connected) {
          queueData = ({ previous: [], current: null, upcoming: [], truncated: false });
          queueItems = [];
          lyricsData = ({ state: "idle", source: "", instrumental: false, synced: false, current: null, next: null, lines: [], truncated: false });
        }
        return;
      }
      var idStr = String(value.id || "");
      var entry = pending[idStr];
      if (!entry) return;
      var operation = entry.op;
      var next = Object.assign({}, pending);
      delete next[idStr];
      pending = next;
      busy = Object.keys(pending).length > 0;
      if (["queue", "search", "lyrics", "providers"].indexOf(operation) !== -1 && latest[operation] !== idStr) return;
      if (value.ok !== true) {
        lastError = friendlyError(String(value.error || ""));
        return;
      }
      lastError = "";
      if (operation === "queue") {
        queueData = value.result || ({ previous: [], current: null, upcoming: [], truncated: false });
        queueItems = flattenQueue(queueData);
      } else if (operation === "search") {
        searchResults = Array.isArray(value.result) ? value.result : [];
      } else if (operation === "lyrics") {
        lyricsData = value.result || ({ state: "idle", source: "", instrumental: false, synced: false, current: null, next: null, lines: [], truncated: false });
      } else if (operation === "providers") {
        providers = Array.isArray(value.result) ? value.result : [];
      } else if (operation === "mute" && value.result) {
        muted = value.result.muted === true;
      } else if (operation === "play_link" || operation === "play_next_link" || operation === "add_link" || operation === "play_local") {
        request("queue", {});
      }
    } catch (error) {
      busy = Object.keys(pending).length > 0;
      lastError = "Invalid Sonora bridge response.";
    }
  }

  onActiveChanged: {
    reset();
    connectionStatus = active ? "Connecting Sonora…" : "Panel closed";
    lastError = "";
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.active && Object.keys(root.pending).length > 0
    onTriggered: {
      var next = Object.assign({}, root.pending), expired = false;
      for (var key in next) {
        if (Date.now() - next[key].started > 18000) {
          delete next[key];
          expired = true;
        }
      }
      if (expired) {
        root.pending = next;
        root.busy = Object.keys(next).length > 0;
        root.lastError = "Sonora request timed out.";
      }
    }
  }

  Process {
    id: worker
    command: ["/usr/bin/python3", root.scriptPath]
    running: root.active
    stdinEnabled: true
    stdout: SplitParser { onRead: function(line) { root.receive(String(line)); } }
    onExited: function(exitCode, exitStatus) {
      root.reset();
      if (root.active && exitCode !== 0) root.connectionStatus = "Sonora bridge stopped; reopen panel to retry.";
    }
  }
}
