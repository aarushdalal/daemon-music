import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.Ui as Ui
import qs.Commons
import qs.Commons as Palette
import "ProviderModel.js" as Model

Item {
  id: root

  property var shell: null
  property bool isOpen: false
  property Item popupAnchor: null
  property QtObject popupBar: null

  property string provider: "spotify"
  property var bindings: ({})
  property bool settingsReady: false
  property bool showSessions: false
  property string localError: ""

  // Spotify browsing state
  property string spotifyTab: "playlists"
  property string playlistName: ""
  property string lastCapabilities: ""

  // Sonora workspace state
  property string sonoraTab: "queue"
  property string sonoraSearchKind: ""
  property bool sonoraLocalSearch: false

  property string query: ""
  property string pendingProvider: ""
  property int switchAttempts: 0
  property real displayedPosition: 0

  readonly property var players: Mpris.players ? Mpris.players.values : []
  readonly property string homeDir: Quickshell.env("HOME")
  readonly property string sonoraCacheDir: homeDir + "/.cache/sonora"
  readonly property string settingsPath: Quickshell.env("DAEMON_MUSIC_SETTINGS_PATH") || homeDir + "/.config/omarchy/daemon-music.json"

  readonly property var spotifyPlayerObj: Model.autoBoundPlayer(players, bindings, "spotify")
  readonly property var sonoraPlayerObj: Model.autoBoundPlayer(players, bindings, "sonora")
  readonly property string boundKey: String(bindings[provider] || Model.EXACT_BUS[provider] || "")
  readonly property var selectedPlayer: Model.autoBoundPlayer(players, bindings, provider)
  readonly property bool hasExplicitBinding: !!bindings[provider]
  readonly property bool switching: pendingProvider !== ""
  readonly property bool controllable: !switching && !!selectedPlayer && selectedPlayer.canControl

  readonly property bool spotifyReady: provider === "spotify" && spotifyBridge.connected
  readonly property bool sonoraReady: provider === "sonora" && sonoraBridge.connected

  readonly property var spotifyRawItems: spotifyTab === "queue" ? spotifyBridge.queue : (spotifyTab === "tracks" ? spotifyBridge.playlistItems : spotifyBridge.playlists)
  readonly property var spotifyVisibleItems: spotifyReady ? Model.filtered(spotifyRawItems, query) : []

  readonly property var sonoraQueueEntries: {
    var d = sonoraBridge.queueData || {};
    var out = [];
    if (d.current) out.push(d.current);
    var up = Array.isArray(d.upcoming) ? d.upcoming : [];
    for (var i = 0; i < up.length; i++) out.push(up[i]);
    var prev = Array.isArray(d.previous) ? d.previous : [];
    for (var j = prev.length - 1; j >= 0; j--) out.push(prev[j]);
    return out;
  }
  readonly property var sonoraVisibleQueue: sonoraReady ? Model.filtered(sonoraQueueEntries, query) : []

  readonly property var sonoraCurrentInfo: sonoraBridge.current
  readonly property var sonoraTrackInfo: sonoraCurrentInfo && sonoraCurrentInfo.track ? sonoraCurrentInfo.track : null

  readonly property string activeTitle: {
    if (selectedPlayer && selectedPlayer.trackTitle) return String(selectedPlayer.trackTitle);
    if (provider === "sonora" && sonoraTrackInfo && sonoraTrackInfo.title) return String(sonoraTrackInfo.title);
    return selectedPlayer ? "Nothing playing" : (providerLabel(provider) + " is not running");
  }
  readonly property string activeArtist: {
    if (selectedPlayer && selectedPlayer.trackArtist) return String(selectedPlayer.trackArtist);
    if (provider === "sonora" && sonoraTrackInfo && sonoraTrackInfo.artist) return String(sonoraTrackInfo.artist);
    return selectedPlayer ? "" : "Launch " + providerLabel(provider) + " or bind an active session.";
  }
  readonly property string activeAlbum: {
    if (selectedPlayer && selectedPlayer.trackAlbum) return String(selectedPlayer.trackAlbum);
    if (provider === "sonora" && sonoraTrackInfo && sonoraTrackInfo.album) return String(sonoraTrackInfo.album);
    return "";
  }
  readonly property string activeArtSource: {
    var mprisArt = selectedPlayer ? Model.safeArt(selectedPlayer.trackArtUrl, sonoraCacheDir) : "";
    if (mprisArt) return mprisArt;
    if (provider === "sonora" && sonoraTrackInfo && sonoraTrackInfo.cover) return Model.safeArt(sonoraTrackInfo.cover, sonoraCacheDir);
    return "";
  }
  readonly property real activeLength: {
    if (selectedPlayer && selectedPlayer.lengthSupported && selectedPlayer.length > 0) return selectedPlayer.length;
    if (provider === "sonora" && sonoraTrackInfo && sonoraTrackInfo.duration > 0) return sonoraTrackInfo.duration;
    return 0;
  }

  function resolvePopupAnchor() {
    popupAnchor = null;
    popupBar = null;
    var candidateBar = shell && shell.bar ? shell.bar : null;
    if (!candidateBar || candidateBar.barHidden || !candidateBar.moduleSlots || typeof candidateBar.slotWindow !== "function") return;
    var screenName = typeof candidateBar.focusedScreenName === "function" ? candidateBar.focusedScreenName() : "";
    var fallback = null;
    for (var i = 0; i < candidateBar.moduleSlots.length; i++) {
      var slot = candidateBar.moduleSlots[i];
      var item = slot && slot.activeItem;
      if (!item || item.visible === false || item.width <= 0) continue;
      var window = candidateBar.slotWindow(slot);
      if (!window || !window.screen) continue;
      if (!fallback) fallback = item;
      if (screenName && window.screen.name === screenName) {
        popupAnchor = item;
        popupBar = candidateBar;
        return;
      }
    }
    if (fallback && !screenName) { popupAnchor = fallback; popupBar = candidateBar; }
  }

  function open(payloadJson) {
    resolvePopupAnchor();
    isOpen = true;
    autoBindKnownPlayers();
    if (payloadJson) {
      try {
        var payload = JSON.parse(payloadJson);
        if (Model.PROVIDERS.indexOf(payload.provider) !== -1) chooseProvider(payload.provider);
        if (payload.provider === "sonora" || (!payload.provider && provider === "sonora")) {
          if (["queue", "search", "lyrics", "providers"].indexOf(payload.view) !== -1) selectSonoraTab(payload.view);
        } else {
          if (["playlists", "queue"].indexOf(payload.view) !== -1) selectSpotifyTab(payload.view);
        }
      } catch (e) { localError = "Invalid panel request."; }
    }
    Qt.callLater(function() {
      if (root.provider === "sonora" && root.sonoraTab === "search") sonoraSearchInput.forceActiveFocus();
      else spotifySearch.forceActiveFocus();
    });
  }

  function close() { isOpen = false; }
  function requestClose() {
    if (shell) shell.hide("daemon0.music");
    else close();
  }

  function saveSettings() {
    if (!settingsReady) return;
    settingsFile.setText(JSON.stringify({ schema: 1, provider: provider, bindings: bindings }, null, 2) + "\n");
  }

  function autoBindKnownPlayers() {
    if (!settingsReady) return;
    var changed = false;
    var next = Object.assign({}, bindings);
    for (var i = 0; i < Model.PROVIDERS.length; i++) {
      var p = Model.PROVIDERS[i];
      var bus = Model.EXACT_BUS[p];
      if (!next[p] && Model.findPlayer(players, bus)) {
        next[p] = bus;
        changed = true;
      }
    }
    if (changed) {
      bindings = next;
      saveSettings();
    }
  }

  function bindSession(key) {
    var candidate = Model.findPlayer(players, key);
    if (!candidate) { localError = "That player session disappeared."; return; }
    if (!Model.compatiblePlayer(provider, candidate)) {
      localError = provider === "spotify"
        ? "Spotify binds strictly to org.mpris.MediaPlayer2.spotify."
        : "Sonora binds strictly to org.mpris.MediaPlayer2.sonora.";
      return;
    }
    var next = {};
    for (var name in bindings) if (bindings[name] !== key) next[name] = bindings[name];
    next[provider] = key;
    bindings = next;
    showSessions = false;
    localError = "";
    saveSettings();
  }

  function unbind() {
    var next = {};
    for (var name in bindings) if (name !== provider) next[name] = bindings[name];
    bindings = next;
    saveSettings();
  }

  function finishSwitch(destination) {
    pendingProvider = "";
    provider = destination;
    query = "";
    localError = "";
    if (destination === "spotify") {
      spotifyTab = "playlists";
      playlistName = "";
      spotifyList.currentIndex = -1;
      refreshSpotify();
    } else {
      refreshSonora();
    }
    saveSettings();
  }

  function chooseProvider(destination) {
    if (Model.PROVIDERS.indexOf(destination) === -1) return;
    if (switching || destination === provider) return;
    var current = selectedPlayer;
    if (current && current.isPlaying) {
      if (!current.canPause) { localError = "Pause the current player before switching providers."; return; }
      current.pause();
      pendingProvider = destination;
      switchAttempts = 0;
      switchTimer.restart();
    } else {
      finishSwitch(destination);
    }
  }

  function otherProviderPlaying() {
    for (var i = 0; i < Model.PROVIDERS.length; i++) {
      var name = Model.PROVIDERS[i];
      if (name === provider) continue;
      var other = Model.autoBoundPlayer(players, bindings, name);
      if (other && other.isPlaying) return true;
    }
    return false;
  }

  function transport(action) {
    var p = selectedPlayer;
    if (!controllable || !p) { localError = providerLabel(provider) + " player is unavailable."; return; }
    if (action === "play" && otherProviderPlaying()) { localError = "Pause the other active provider before starting playback."; return; }
    localError = "";
    if (action === "pause" && p.canPause) p.pause();
    else if (action === "play" && p.canPlay) p.play();
    else if (action === "next" && p.canGoNext) p.next();
    else if (action === "previous" && p.canGoPrevious) p.previous();
    else localError = "This player does not support that action.";
  }

  function seekTo(value) {
    var p = selectedPlayer;
    if (controllable && p.canSeek && p.positionSupported && p.lengthSupported) {
      p.position = Math.max(0, Math.min(p.length, value));
      displayedPosition = p.position;
    }
  }

  function setVolume(value) {
    var p = selectedPlayer;
    if (controllable && p.volumeSupported) p.volume = Math.max(0, Math.min(1, value));
  }

  function launchActiveApp() {
    localError = "";
    if (provider === "sonora") {
      if (sonoraBridge.connected) return;
      sonoraBridge.request("launch", {});
    } else {
      Quickshell.execDetached([homeDir + "/.local/bin/spotify"]);
    }
  }

  // --- Spotify helpers ---
  function spotifyCap(name) { return spotifyReady && spotifyBridge.capabilities && spotifyBridge.capabilities[name] === true; }
  function refreshSpotify() {
    localError = "";
    if (spotifyTab === "queue" && spotifyCap("queue")) spotifyBridge.request("queue", {});
    else if (spotifyTab === "playlists" && spotifyCap("playlists")) spotifyBridge.request("playlists", {});
  }
  function selectSpotifyTab(value) {
    spotifyTab = value;
    query = "";
    spotifyList.currentIndex = -1;
    refreshSpotify();
  }
  function activateSpotifyItem(item) {
    if (!item || switching) return;
    if (spotifyTab === "playlists") {
      if (!spotifyCap("playlist_items")) return;
      playlistName = Model.itemTitle(item);
      spotifyTab = "tracks";
      query = "";
      spotifyBridge.request("playlist_items", { uri: item.uri });
    } else {
      playSpotifyUri(item.uri);
    }
  }
  function playSpotifyUri(uri) {
    if (!spotifyCap("play") || !uri || !selectedPlayer || switching) return;
    if (otherProviderPlaying()) {
      localError = "Pause the other active provider before starting playback.";
      return;
    }
    localError = "";
    spotifyBridge.request("play", { uri: uri });
  }
  function queueSpotifyUri(uri) {
    if (spotifyCap("add_to_queue") && uri) spotifyBridge.request("add_to_queue", { uri: uri });
  }

  // --- Sonora helpers ---
  function refreshSonora() {
    localError = "";
    if (!sonoraBridge.connected) {
      sonoraBridge.request("status", {});
      return;
    }
    if (sonoraTab === "queue") sonoraBridge.request("queue", {});
    else if (sonoraTab === "lyrics") sonoraBridge.request("lyrics", {});
    else if (sonoraTab === "providers") sonoraBridge.request("providers", {});
  }
  function selectSonoraTab(value) {
    sonoraTab = value;
    localError = "";
    if (value === "search") {
      Qt.callLater(function() { sonoraSearchInput.forceActiveFocus(); });
    } else {
      query = "";
      refreshSonora();
    }
  }
  function runSonoraSearch(localAction) {
    var term = String(sonoraSearchInput.text || "").trim();
    if (!term) { localError = "Type something to search Sonora."; return; }
    localError = "";
    if (sonoraLocalSearch && localAction) {
      if (otherProviderPlaying()) { localError = "Pause Spotify before starting Sonora playback."; return; }
      sonoraBridge.request("play_local", { query: term, kind: sonoraSearchKind || "song", action: localAction });
      return;
    }
    sonoraBridge.request("search", { query: term, kind: sonoraSearchKind, limit: 25 });
  }
  function sonoraAction(op, link) {
    if (!link || switching) return;
    if (op === "play_link" && otherProviderPlaying()) {
      localError = "Pause Spotify before starting Sonora playback.";
      return;
    }
    localError = "";
    sonoraBridge.request(op, { link: link });
  }

  function providerLabel(value) { return value === "sonora" ? "Sonora" : "Spotify"; }

  function statusSummary() {
    if (switching) return "Switching provider…";
    if (provider === "spotify") {
      if (spotifyBridge.connected) return selectedPlayer ? "Connected · MPRIS + Spicetify" : "Spicetify ready · Open Spotify";
      return selectedPlayer ? "MPRIS connected · " + spotifyBridge.connectionStatus : "Spotify not running";
    }
    if (sonoraBridge.connected) {
      var slug = sonoraBridge.activeProviderSlug;
      return slug ? ("Connected · " + slug) : "Connected · Sonora IPC";
    }
    return selectedPlayer ? "MPRIS connected" : "Sonora not running";
  }

  FileView {
    id: settingsFile
    path: root.settingsPath
    printErrors: false
    atomicWrites: true
    onLoaded: {
      try {
        var saved = JSON.parse(text());
        if (saved.schema !== 1) throw new Error("Unsupported settings schema");
        root.bindings = Model.validBindings(saved.bindings);
        root.provider = Model.validProvider(saved.provider);
      } catch (e) { root.localError = "Music settings reset to Spotify/Sonora defaults."; }
      root.settingsReady = true;
      root.autoBindKnownPlayers();
    }
    onLoadFailed: {
      root.settingsReady = true;
      root.autoBindKnownPlayers();
    }
  }

  onPlayersChanged: autoBindKnownPlayers()

  SpotifyBridge { id: spotifyBridge; active: root.isOpen && root.provider === "spotify" }
  SonoraBridge { id: sonoraBridge; active: root.isOpen && root.provider === "sonora" }

  Connections {
    target: spotifyBridge
    function onConnectedChanged() {
      if (!spotifyBridge.connected) root.lastCapabilities = "";
      if (spotifyBridge.connected && root.isOpen && root.provider === "spotify") root.refreshSpotify();
    }
    function onCapabilitiesChanged() {
      var signature = JSON.stringify(spotifyBridge.capabilities || {});
      var changed = signature !== root.lastCapabilities;
      root.lastCapabilities = signature;
      if (changed && spotifyBridge.connected && root.isOpen && root.provider === "spotify") root.refreshSpotify();
    }
  }

  Connections {
    target: sonoraBridge
    function onConnectedChanged() {
      if (sonoraBridge.connected && root.isOpen && root.provider === "sonora") root.refreshSonora();
    }
    function onCurrentChanged() {
      if (sonoraBridge.connected && root.isOpen && root.provider === "sonora") {
        if (root.sonoraTab === "lyrics") sonoraBridge.request("lyrics", {});
        else if (root.sonoraTab === "queue") sonoraBridge.request("queue", {});
      }
    }
  }

  Timer {
    id: switchTimer
    interval: 100
    onTriggered: {
      var old = root.selectedPlayer;
      if (!old || !old.isPlaying) root.finishSwitch(root.pendingProvider);
      else if (++root.switchAttempts >= 20) {
        root.pendingProvider = "";
        root.localError = "The current player did not confirm pause. Provider switch cancelled.";
      } else restart();
    }
  }

  Timer {
    interval: 1000
    running: root.isOpen && !!root.selectedPlayer && root.selectedPlayer.isPlaying
    repeat: true
    onTriggered: root.displayedPosition = root.selectedPlayer ? root.selectedPlayer.position : 0
  }

  onSelectedPlayerChanged: displayedPosition = selectedPlayer && selectedPlayer.positionSupported ? selectedPlayer.position : 0

  MusicKeyboardPanel {
    id: popup
    anchorItem: root.popupAnchor
    bar: root.popupBar
    centerOnBar: true
    owner: QtObject { function close() { root.requestClose(); } }
    open: root.isOpen
    focusTarget: root.provider === "sonora" && root.sonoraTab === "search" ? sonoraSearchInput : spotifySearch
    contentWidth: fittedContentWidth(Style.space(880))
    contentHeight: cappedContentHeight(Style.space(root.showSessions ? 820 : 790))

    ColumnLayout {
      anchors.fill: parent
      spacing: Style.space(8)

      Keys.onEscapePressed: {
        if (root.provider === "spotify" && root.spotifyTab === "tracks") {
          root.selectSpotifyTab("playlists");
        } else {
          root.requestClose();
        }
      }

      Keys.onPressed: function(event) {
        if (event.modifiers & Qt.ControlModifier) {
          if (event.key === Qt.Key_1) { root.chooseProvider("spotify"); event.accepted = true; }
          else if (event.key === Qt.Key_2) { root.chooseProvider("sonora"); event.accepted = true; }
          else if (event.key === Qt.Key_Q) {
            if (root.provider === "spotify") { root.selectSpotifyTab("queue"); spotifySearch.forceActiveFocus(); }
            else { root.selectSonoraTab("queue"); }
            event.accepted = true;
          } else if (event.key === Qt.Key_L) {
            if (root.provider === "spotify") { root.selectSpotifyTab("playlists"); spotifySearch.forceActiveFocus(); }
            else { root.selectSonoraTab("lyrics"); }
            event.accepted = true;
          } else if (event.key === Qt.Key_S && root.provider === "sonora") {
            root.selectSonoraTab("search"); event.accepted = true;
          } else if (event.key === Qt.Key_P && root.provider === "sonora") {
            root.selectSonoraTab("providers"); event.accepted = true;
          } else if (event.key === Qt.Key_R) {
            if (root.provider === "spotify") root.refreshSpotify();
            else root.refreshSonora();
            event.accepted = true;
          } else if (event.key === Qt.Key_F) {
            if (root.provider === "sonora" && root.sonoraTab === "search") sonoraSearchInput.forceActiveFocus();
            else if (root.provider === "sonora") sonoraQueueFilter.forceActiveFocus();
            else spotifySearch.forceActiveFocus();
            event.accepted = true;
          }
        }
      }

      // --- Header Row ---
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        MusicText {
          text: "DAEMON Music"
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Ui.BorderSurface {
          Layout.preferredHeight: statusLabel.implicitHeight + Style.space(8)
          Layout.preferredWidth: statusLabel.implicitWidth + Style.space(16)
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : height / 2
          color: (root.spotifyReady || root.sonoraReady || !!root.selectedPlayer)
            ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
            : Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
          borderSpec: Border.controlSpec("normal", Palette.Color.foreground, Palette.Color.accent)

          MusicText {
            id: statusLabel
            anchors.centerIn: parent
            text: root.statusSummary()
            font.pixelSize: Style.font.caption
            opacity: 0.9
          }
        }

        Item { Layout.fillWidth: true }

        Ui.Button {
          text: "Launch " + root.providerLabel(root.provider)
          iconText: "󰐊"
          visible: !root.selectedPlayer && !(root.provider === "sonora" && root.sonoraBridge.connected)
          focusable: true
          selected: true
          onClicked: root.launchActiveApp()
        }

        Ui.Button {
          text: root.showSessions ? "Hide sessions" : "Sessions"
          focusable: true
          selected: root.showSessions
          enabled: !root.switching
          onClicked: root.showSessions = !root.showSessions
        }

        Ui.Button {
          iconText: "󰅖"
          tooltipText: "Close (Esc)"
          focusable: true
          onClicked: root.requestClose()
        }
      }

      // --- Provider Switcher ---
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Repeater {
          model: Model.PROVIDERS
          Ui.Button {
            required property string modelData
            readonly property var provPlayer: modelData === "spotify" ? root.spotifyPlayerObj : root.sonoraPlayerObj
            readonly property bool provPlaying: !!(provPlayer && provPlayer.isPlaying)
            readonly property bool provRunning: !!provPlayer || (modelData === "sonora" && sonoraBridge.connected)

            Layout.fillWidth: true
            focusable: true
            bordered: true
            selected: root.provider === modelData
            enabled: !root.switching
            iconText: provPlaying ? "󰐊" : (provRunning ? "󰝚" : "")
            text: root.providerLabel(modelData) + (provPlaying ? " · Playing" : (provRunning ? " · Ready" : ""))
            tooltipText: modelData === "spotify" ? "Spotify desktop + Spicetify (Ctrl+1)" : "Sonora streaming + IPC (Ctrl+2)"
            onClicked: root.chooseProvider(modelData)
          }
        }
      }

      // --- Optional Manual Session Binding Drawer ---
      Ui.BorderSurface {
        visible: root.showSessions
        Layout.fillWidth: true
        Layout.preferredHeight: sessionsCol.implicitHeight + Style.space(16)
        radius: Style.cornerRadius
        color: Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
        borderSpec: Border.controlSpec("normal", Palette.Color.foreground, Palette.Color.accent)

        ColumnLayout {
          id: sessionsCol
          anchors.fill: parent
          anchors.margins: Style.space(8)
          spacing: Style.space(6)

          RowLayout {
            Layout.fillWidth: true
            MusicText {
              Layout.fillWidth: true
              wrapMode: Text.Wrap
              font.pixelSize: Style.font.bodySmall
              text: root.provider === "spotify"
                ? "Spotify binds to org.mpris.MediaPlayer2.spotify. Available MPRIS sessions:"
                : "Sonora binds to org.mpris.MediaPlayer2.sonora. Available MPRIS sessions:"
              opacity: 0.85
            }
            Ui.Button {
              text: "Unbind"
              visible: root.hasExplicitBinding
              focusable: true
              onClicked: root.unbind()
            }
          }

          ListView {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Style.space(96), contentHeight)
            clip: true
            model: root.players
            spacing: Style.space(4)
            delegate: Rectangle {
              required property var modelData
              readonly property bool matchesProvider: Model.compatiblePlayer(root.provider, modelData)
              width: ListView.view.width
              height: Style.space(40)
              radius: Style.cornerRadius
              color: activeFocus
                ? Style.focusFillFor(Palette.Color.foreground, Palette.Color.accent)
                : (matchesProvider ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent) : Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent))
              activeFocusOnTab: true
              Keys.onReturnPressed: root.bindSession(String(modelData.dbusName))
              Keys.onSpacePressed: root.bindSession(String(modelData.dbusName))

              RowLayout {
                anchors.fill: parent
                anchors.margins: Style.space(6)
                Column {
                  Layout.fillWidth: true
                  MusicText { width: parent.width; elide: Text.ElideRight; font.bold: true; text: String(modelData.identity || "Player") }
                  MusicText { width: parent.width; elide: Text.ElideRight; font.pixelSize: Style.font.caption; opacity: 0.75; text: String(modelData.dbusName || "") }
                }
                MusicText {
                  visible: matchesProvider
                  text: "Compatible"
                  font.pixelSize: Style.font.caption
                  color: Palette.Color.accent
                }
              }
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.bindSession(String(modelData.dbusName)) }
            }
          }

          MusicText {
            visible: root.players.length === 0
            text: "No MPRIS players active. Launch Spotify or Sonora first."
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            font.pixelSize: Style.font.bodySmall
            opacity: 0.75
          }
        }
      }

      // --- Now Playing Hero + Transport Card ---
      Ui.BorderSurface {
        Layout.fillWidth: true
        Layout.preferredHeight: heroColumn.implicitHeight + Style.space(20)
        radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(8)
        color: Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
        borderSpec: Border.controlSpec("normal", Palette.Color.foreground, Palette.Color.accent)

        ColumnLayout {
          id: heroColumn
          anchors.fill: parent
          anchors.margins: Style.space(10)
          spacing: Style.space(8)

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(12)

            Ui.BorderSurface {
              Layout.preferredWidth: Style.space(76)
              Layout.preferredHeight: Style.space(76)
              radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)
              color: Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
              borderSpec: Border.controlSpec("normal", Palette.Color.foreground, Palette.Color.accent)
              clip: true

              Image {
                anchors.fill: parent
                source: root.activeArtSource
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: source !== "" && status === Image.Ready
              }
              MusicText {
                anchors.centerIn: parent
                visible: root.activeArtSource === ""
                text: "󰝚"
                font.pixelSize: Style.font.title * 1.4
                opacity: 0.75
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(2)

              MusicText {
                Layout.fillWidth: true
                text: root.activeTitle
                font.pixelSize: Style.font.subtitle
                font.bold: true
                elide: Text.ElideRight
              }
              MusicText {
                Layout.fillWidth: true
                text: root.activeArtist
                elide: Text.ElideRight
                opacity: 0.85
                visible: text !== ""
              }
              RowLayout {
                Layout.fillWidth: true
                spacing: Style.space(8)
                visible: root.activeAlbum !== "" || (root.provider === "sonora" && sonoraBridge.originLabel !== "")
                MusicText {
                  Layout.fillWidth: true
                  text: root.activeAlbum
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                  opacity: 0.65
                  visible: text !== ""
                }
                MusicText {
                  text: root.provider === "sonora" && sonoraBridge.originLabel ? sonoraBridge.originLabel : ""
                  font.pixelSize: Style.font.caption
                  color: Palette.Color.accent
                  visible: text !== ""
                }
              }
            }

            // Quick Sonora Like & Mute actions
            RowLayout {
              spacing: Style.space(6)
              visible: root.provider === "sonora" && sonoraBridge.connected
              Ui.Button {
                iconText: sonoraBridge.liked ? "󰓏" : "󰓎"
                tooltipText: sonoraBridge.liked ? "Remove from Favorites" : "Favorite Track"
                selected: sonoraBridge.liked
                focusable: true
                enabled: !sonoraBridge.busy
                onClicked: sonoraBridge.request("like", {})
              }
              Ui.Button {
                iconText: sonoraBridge.muted ? "" : ""
                tooltipText: "Toggle Sonora Mute"
                selected: sonoraBridge.muted
                focusable: true
                enabled: !sonoraBridge.busy
                onClicked: sonoraBridge.request("mute", {})
              }
            }
          }

          // Seek Scrubber
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            visible: !!root.selectedPlayer && root.selectedPlayer.positionSupported && root.activeLength > 0

            MusicText {
              text: Model.duration(root.displayedPosition)
              font.pixelSize: Style.font.caption
              Layout.preferredWidth: Style.space(38)
              opacity: 0.8
            }
            Ui.PanelSlider {
              Layout.fillWidth: true
              enabled: root.controllable && root.selectedPlayer.canSeek
              minimum: 0
              maximum: Math.max(1, root.activeLength)
              value: root.displayedPosition
              trackColor: Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
              activeFocusOnTab: true
              Keys.onLeftPressed: root.seekTo(root.displayedPosition - 10)
              Keys.onRightPressed: root.seekTo(root.displayedPosition + 10)
              onReleased: function(value) { root.seekTo(value); }
            }
            MusicText {
              text: Model.duration(root.activeLength)
              font.pixelSize: Style.font.caption
              Layout.preferredWidth: Style.space(38)
              horizontalAlignment: Text.AlignRight
              opacity: 0.8
            }
          }

          // Transport & Volume Controls
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)

            Ui.Button {
              text: "Shuffle"
              focusable: true
              visible: !!root.selectedPlayer && root.selectedPlayer.shuffleSupported
              enabled: root.controllable
              selected: !!root.selectedPlayer && root.selectedPlayer.shuffle
              onClicked: if (root.controllable && root.selectedPlayer.shuffleSupported) root.selectedPlayer.shuffle = !root.selectedPlayer.shuffle
            }
            Ui.Button {
              iconText: "󰒮"
              tooltipText: "Previous"
              focusable: true
              enabled: root.controllable && root.selectedPlayer.canGoPrevious
              onClicked: root.transport("previous")
            }
            Ui.Button {
              iconText: root.selectedPlayer && root.selectedPlayer.isPlaying ? "󰏤" : "󰐊"
              text: root.selectedPlayer && root.selectedPlayer.isPlaying ? "Pause" : "Play"
              focusable: true
              selected: true
              enabled: root.controllable && (root.selectedPlayer.isPlaying ? root.selectedPlayer.canPause : root.selectedPlayer.canPlay)
              onClicked: root.transport(root.selectedPlayer.isPlaying ? "pause" : "play")
            }
            Ui.Button {
              iconText: "󰒭"
              tooltipText: "Next"
              focusable: true
              enabled: root.controllable && root.selectedPlayer.canGoNext
              onClicked: root.transport("next")
            }
            Ui.Button {
              text: root.selectedPlayer && root.selectedPlayer.loopState === MprisLoopState.Track ? "Repeat 1" : (root.selectedPlayer && root.selectedPlayer.loopState === MprisLoopState.Playlist ? "Repeat All" : "Repeat")
              focusable: true
              visible: !!root.selectedPlayer && root.selectedPlayer.loopSupported
              enabled: root.controllable
              selected: !!root.selectedPlayer && root.selectedPlayer.loopState !== MprisLoopState.None
              onClicked: if (root.controllable && root.selectedPlayer.loopSupported) {
                var p = root.selectedPlayer;
                p.loopState = p.loopState === MprisLoopState.None ? MprisLoopState.Playlist : (p.loopState === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None);
              }
            }

            Item { Layout.fillWidth: true }

            RowLayout {
              spacing: Style.space(6)
              visible: !!root.selectedPlayer && root.selectedPlayer.volumeSupported
              MusicText { text: "󰕾"; font.pixelSize: Style.font.body; opacity: 0.8 }
              Ui.PanelSlider {
                Layout.preferredWidth: Style.space(130)
                enabled: root.controllable
                minimum: 0
                maximum: 1
                value: root.selectedPlayer ? root.selectedPlayer.volume : 0
                trackColor: Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
                activeFocusOnTab: true
                Keys.onLeftPressed: root.setVolume(value - 0.05)
                Keys.onRightPressed: root.setVolume(value + 0.05)
                onMoved: function(value) { root.setVolume(value); }
              }
              MusicText {
                text: Math.round((root.selectedPlayer ? root.selectedPlayer.volume : 0) * 100) + "%"
                font.pixelSize: Style.font.caption
                Layout.preferredWidth: Style.space(34)
                horizontalAlignment: Text.AlignRight
                opacity: 0.8
              }
            }
          }
        }
      }

      // --- Error Banner ---
      MusicText {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: root.localError || (root.provider === "spotify" ? spotifyBridge.lastError : sonoraBridge.lastError)
        visible: text !== ""
        color: Palette.Color.urgent
        font.pixelSize: Style.font.bodySmall
      }

      // =========================================================================
      // SPOTIFY WORKSPACE
      // =========================================================================
      ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: Style.space(6)
        visible: root.provider === "spotify"

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Ui.Button {
            text: "Playlists"
            focusable: true
            selected: root.spotifyTab === "playlists"
            enabled: root.spotifyCap("playlists")
            onClicked: root.selectSpotifyTab("playlists")
          }
          Ui.Button {
            text: "Queue"
            focusable: true
            selected: root.spotifyTab === "queue"
            enabled: root.spotifyCap("queue")
            onClicked: root.selectSpotifyTab("queue")
          }
          Ui.Button {
            iconText: "󰅁"
            text: "Back"
            focusable: true
            visible: root.spotifyTab === "tracks"
            enabled: root.spotifyCap("playlists")
            onClicked: root.selectSpotifyTab("playlists")
          }
          MusicText {
            Layout.fillWidth: true
            text: root.spotifyTab === "tracks" ? root.playlistName : ""
            elide: Text.ElideRight
            font.bold: true
            opacity: 0.9
          }
          MusicText {
            visible: root.spotifyReady
            text: root.spotifyVisibleItems.length + (root.spotifyVisibleItems.length === 1 ? " item" : " items")
            font.pixelSize: Style.font.caption
            opacity: 0.65
          }
          Ui.Button {
            iconText: "󰑐"
            text: "Refresh"
            focusable: true
            enabled: root.spotifyCap(root.spotifyTab === "queue" ? "queue" : "playlists") && root.spotifyTab !== "tracks"
            onClicked: root.refreshSpotify()
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)
          Ui.TextField {
            id: spotifySearch
            Layout.fillWidth: true
            placeholderText: "Filter loaded playlists or tracks…"
            text: root.query
            onTextEdited: root.query = text
            Keys.onDownPressed: { if (spotifyList.count > 0) { spotifyList.currentIndex = 0; spotifyList.forceActiveFocus(); } }
            Keys.onEscapePressed: root.requestClose()
          }
          Ui.Button {
            iconText: "󰅖"
            visible: root.query !== ""
            tooltipText: "Clear filter"
            onClicked: { root.query = ""; spotifySearch.forceActiveFocus(); }
          }
        }

        ListView {
          id: spotifyList
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: Style.space(60)
          clip: true
          spacing: Style.space(4)
          model: root.spotifyVisibleItems
          keyNavigationEnabled: true
          activeFocusOnTab: true
          Keys.onReturnPressed: if (currentIndex >= 0 && currentIndex < count) root.activateSpotifyItem(root.spotifyVisibleItems[currentIndex])
          Keys.onEnterPressed: if (currentIndex >= 0 && currentIndex < count) root.activateSpotifyItem(root.spotifyVisibleItems[currentIndex])
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_J) { incrementCurrentIndex(); event.accepted = true; }
            else if (event.key === Qt.Key_K) { decrementCurrentIndex(); event.accepted = true; }
            else if (event.key === Qt.Key_Slash) { spotifySearch.forceActiveFocus(); event.accepted = true; }
            else if (event.key === Qt.Key_Backspace && root.spotifyTab === "tracks") { root.selectSpotifyTab("playlists"); event.accepted = true; }
            else if (event.key === Qt.Key_Q && currentIndex >= 0 && root.spotifyTab !== "playlists") { root.queueSpotifyUri(root.spotifyVisibleItems[currentIndex].uri); event.accepted = true; }
          }

          delegate: Rectangle {
            id: spotifyEntry
            required property var modelData
            required property int index
            width: ListView.view.width
            height: Style.space(46)
            radius: Style.cornerRadius
            color: ListView.isCurrentItem
              ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
              : Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)

            RowLayout {
              anchors.fill: parent
              anchors.margins: Style.space(6)
              spacing: Style.space(8)

              MusicText {
                text: String(spotifyEntry.index + 1)
                font.pixelSize: Style.font.caption
                Layout.preferredWidth: Style.space(26)
                horizontalAlignment: Text.AlignRight
                opacity: 0.55
              }
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                MusicText { Layout.fillWidth: true; text: Model.itemTitle(spotifyEntry.modelData); elide: Text.ElideRight; font.bold: ListView.isCurrentItem }
                MusicText { Layout.fillWidth: true; text: Model.itemDetail(spotifyEntry.modelData); elide: Text.ElideRight; font.pixelSize: Style.font.caption; opacity: 0.7; visible: text !== "" }
              }
              Ui.Button {
                iconText: root.spotifyTab === "playlists" ? "" : "󰐊"
                text: root.spotifyTab === "playlists" ? "Open" : "Play"
                focusable: true
                enabled: root.spotifyTab === "playlists" ? root.spotifyCap("playlist_items") : root.spotifyCap("play") && !!root.selectedPlayer && !root.switching
                onClicked: root.activateSpotifyItem(spotifyEntry.modelData)
              }
              Ui.Button {
                iconText: "󰐕"
                text: "Queue"
                visible: root.spotifyTab !== "playlists" && root.spotifyCap("add_to_queue")
                focusable: true
                onClicked: root.queueSpotifyUri(spotifyEntry.modelData.uri)
              }
            }
            TapHandler {
              onTapped: { spotifyList.currentIndex = spotifyEntry.index; spotifyList.forceActiveFocus(); }
              onDoubleTapped: root.activateSpotifyItem(spotifyEntry.modelData)
            }
          }

          MusicText {
            anchors.centerIn: parent
            width: Math.min(parent.width - Style.space(32), Style.space(520))
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            visible: spotifyList.count === 0
            text: !spotifyBridge.connected
              ? "Spicetify extension not connected yet. Open or reload Spotify (with DAEMON Music Spicetify installed) to browse playlists and queue."
              : "No loaded items match. Try clearing the filter or clicking Refresh."
            opacity: 0.7
          }
        }
      }

      // =========================================================================
      // SONORA WORKSPACE
      // =========================================================================
      ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: Style.space(6)
        visible: root.provider === "sonora"

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Ui.Button {
            text: "Queue"
            focusable: true
            selected: root.sonoraTab === "queue"
            onClicked: root.selectSonoraTab("queue")
          }
          Ui.Button {
            iconText: "󰍉"
            text: "Search"
            focusable: true
            selected: root.sonoraTab === "search"
            onClicked: root.selectSonoraTab("search")
          }
          Ui.Button {
            text: "Lyrics"
            focusable: true
            selected: root.sonoraTab === "lyrics"
            onClicked: root.selectSonoraTab("lyrics")
          }
          Ui.Button {
            text: "Providers"
            focusable: true
            selected: root.sonoraTab === "providers"
            onClicked: root.selectSonoraTab("providers")
          }
          Item { Layout.fillWidth: true }
          MusicText {
            visible: root.sonoraReady && sonoraBridge.activeProviderSlug !== ""
            text: "Active: " + sonoraBridge.activeProviderSlug
            font.pixelSize: Style.font.caption
            opacity: 0.7
          }
          Ui.Button {
            iconText: "󰑐"
            text: "Refresh"
            focusable: true
            visible: root.sonoraTab !== "search"
            onClicked: root.refreshSonora()
          }
        }

        // --- Sonora Offline Callout ---
        Ui.BorderSurface {
          visible: !sonoraBridge.connected
          Layout.fillWidth: true
          Layout.fillHeight: true
          radius: Style.cornerRadius
          color: Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
          borderSpec: Border.controlSpec("normal", Palette.Color.foreground, Palette.Color.accent)

          ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(parent.width - Style.space(40), Style.space(480))
            spacing: Style.space(10)

            MusicText {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignHCenter
              font.pixelSize: Style.font.subtitle
              font.bold: true
              text: sonoraBridge.installed ? "Sonora is not running" : "Sonora was not found"
            }
            MusicText {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.Wrap
              opacity: 0.75
              text: sonoraBridge.installed
                ? "Launch Sonora to browse your queue, search across providers, view synced lyrics, and switch streaming accounts."
                : "Install Sonora to enable native queue, search, lyrics, and multi-provider playback."
            }
            Ui.Button {
              Layout.alignment: Qt.AlignHCenter
              iconText: "󰐊"
              text: "Launch Sonora"
              selected: true
              focusable: true
              visible: sonoraBridge.installed
              onClicked: root.launchActiveApp()
            }
          }
        }

        // --- Sonora Queue Tab ---
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(6)
          visible: sonoraBridge.connected && root.sonoraTab === "queue"

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)
            Ui.TextField {
              id: sonoraQueueFilter
              Layout.fillWidth: true
              placeholderText: "Filter Sonora queue…"
              text: root.query
              onTextEdited: root.query = text
              Keys.onDownPressed: { if (sonoraQueueList.count > 0) { sonoraQueueList.currentIndex = 0; sonoraQueueList.forceActiveFocus(); } }
              Keys.onEscapePressed: root.requestClose()
            }
            Ui.Button {
              iconText: "󰅖"
              visible: root.query !== ""
              onClicked: { root.query = ""; sonoraQueueFilter.forceActiveFocus(); }
            }
          }

          ListView {
            id: sonoraQueueList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Style.space(60)
            clip: true
            spacing: Style.space(4)
            model: root.sonoraVisibleQueue
            keyNavigationEnabled: true
            activeFocusOnTab: true
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_J) { incrementCurrentIndex(); event.accepted = true; }
              else if (event.key === Qt.Key_K) { decrementCurrentIndex(); event.accepted = true; }
              else if (event.key === Qt.Key_Slash) { sonoraQueueFilter.forceActiveFocus(); event.accepted = true; }
            }

            delegate: Rectangle {
              id: sqEntry
              required property var modelData
              required property int index
              readonly property bool isNow: modelData.section === "current"
              width: ListView.view.width
              height: Style.space(46)
              radius: Style.cornerRadius
              color: (isNow || ListView.isCurrentItem)
                ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
                : Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)
              opacity: modelData.section === "previous" ? 0.6 : 1.0

              RowLayout {
                anchors.fill: parent
                anchors.margins: Style.space(6)
                spacing: Style.space(8)

                MusicText {
                  text: sqEntry.isNow ? "󰐊" : (sqEntry.modelData.section === "previous" ? "↩" : String(sqEntry.index + 1))
                  font.pixelSize: Style.font.caption
                  Layout.preferredWidth: Style.space(24)
                  horizontalAlignment: Text.AlignCenter
                  color: sqEntry.isNow ? Palette.Color.accent : Palette.Color.foreground
                }
                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: 0
                  MusicText { Layout.fillWidth: true; text: Model.itemTitle(sqEntry.modelData); elide: Text.ElideRight; font.bold: sqEntry.isNow }
                  MusicText { Layout.fillWidth: true; text: Model.itemDetail(sqEntry.modelData); elide: Text.ElideRight; font.pixelSize: Style.font.caption; opacity: 0.72 }
                }
                MusicText {
                  text: sqEntry.isNow ? "Playing" : (sqEntry.modelData.section === "previous" ? "Played" : String(sqEntry.modelData.kind || "context"))
                  font.pixelSize: Style.font.caption
                  color: sqEntry.modelData.kind === "queued" || sqEntry.isNow ? Palette.Color.accent : Palette.Color.foreground
                  opacity: 0.85
                }
                MusicText {
                  text: Model.duration(sqEntry.modelData.duration)
                  font.pixelSize: Style.font.caption
                  opacity: 0.65
                }
              }
              TapHandler { onTapped: { sonoraQueueList.currentIndex = sqEntry.index; sonoraQueueList.forceActiveFocus(); } }
            }

            MusicText {
              anchors.centerIn: parent
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.Wrap
              visible: sonoraQueueList.count === 0
              text: "Sonora queue is empty. Use Search to play or queue tracks."
              opacity: 0.65
            }
          }
        }

        // --- Sonora Search Tab ---
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(6)
          visible: sonoraBridge.connected && root.sonoraTab === "search"

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)
            Ui.TextField {
              id: sonoraSearchInput
              Layout.fillWidth: true
              placeholderText: root.sonoraLocalSearch ? "Search local library to play/queue…" : "Search Sonora catalog (Enter to search)…"
              onAccepted: root.runSonoraSearch("play")
              Keys.onDownPressed: { if (sonoraSearchList.count > 0) { sonoraSearchList.currentIndex = 0; sonoraSearchList.forceActiveFocus(); } }
              Keys.onEscapePressed: root.requestClose()
            }
            Ui.Button {
              iconText: "󰍉"
              text: root.sonoraLocalSearch ? "Play Local" : "Search"
              selected: true
              focusable: true
              enabled: !sonoraBridge.busy
              onClicked: root.runSonoraSearch("play")
            }
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(4)
            Repeater {
              model: [
                { value: "", label: "All" },
                { value: "song", label: "Songs" },
                { value: "album", label: "Albums" },
                { value: "artist", label: "Artists" },
                { value: "playlist", label: "Playlists" }
              ]
              Ui.Button {
                required property var modelData
                text: modelData.label
                selected: root.sonoraSearchKind === modelData.value
                focusable: true
                onClicked: {
                  root.sonoraSearchKind = modelData.value;
                  if (!root.sonoraLocalSearch && String(sonoraSearchInput.text || "").trim() !== "") root.runSonoraSearch("");
                }
              }
            }
            Item { Layout.fillWidth: true }
            Ui.Button {
              text: "Local only"
              selected: root.sonoraLocalSearch
              focusable: true
              tooltipText: "Search and play directly from Sonora's local library (--local)"
              onClicked: root.sonoraLocalSearch = !root.sonoraLocalSearch
            }
            Ui.Button {
              text: "Queue Local"
              visible: root.sonoraLocalSearch
              focusable: true
              enabled: !sonoraBridge.busy
              onClicked: root.runSonoraSearch("add")
            }
          }

          ListView {
            id: sonoraSearchList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Style.space(60)
            clip: true
            spacing: Style.space(4)
            model: sonoraBridge.searchResults
            keyNavigationEnabled: true
            activeFocusOnTab: true
            Keys.onReturnPressed: if (currentIndex >= 0 && currentIndex < count) root.sonoraAction("play_link", sonoraBridge.searchResults[currentIndex].link)
            Keys.onEnterPressed: if (currentIndex >= 0 && currentIndex < count) root.sonoraAction("play_link", sonoraBridge.searchResults[currentIndex].link)
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_J) { incrementCurrentIndex(); event.accepted = true; }
              else if (event.key === Qt.Key_K) { decrementCurrentIndex(); event.accepted = true; }
              else if (event.key === Qt.Key_Slash) { sonoraSearchInput.forceActiveFocus(); event.accepted = true; }
              else if (event.key === Qt.Key_N && currentIndex >= 0) { root.sonoraAction("play_next_link", sonoraBridge.searchResults[currentIndex].link); event.accepted = true; }
              else if (event.key === Qt.Key_Q && currentIndex >= 0) { root.sonoraAction("add_link", sonoraBridge.searchResults[currentIndex].link); event.accepted = true; }
            }

            delegate: Rectangle {
              id: ssEntry
              required property var modelData
              required property int index
              width: ListView.view.width
              height: Style.space(48)
              radius: Style.cornerRadius
              color: ListView.isCurrentItem
                ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
                : Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)

              RowLayout {
                anchors.fill: parent
                anchors.margins: Style.space(6)
                spacing: Style.space(8)

                Ui.BorderSurface {
                  Layout.preferredWidth: Style.space(58)
                  Layout.preferredHeight: Style.space(22)
                  radius: Style.cornerRadius
                  color: Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
                  borderSpec: Border.none()
                  MusicText {
                    anchors.centerIn: parent
                    text: String(ssEntry.modelData.kind || "song").toUpperCase()
                    font.pixelSize: Style.font.caption
                    color: Palette.Color.accent
                  }
                }
                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: 0
                  MusicText { Layout.fillWidth: true; text: Model.itemTitle(ssEntry.modelData); elide: Text.ElideRight; font.bold: ListView.isCurrentItem }
                  MusicText {
                    Layout.fillWidth: true
                    text: (ssEntry.modelData.by ? ssEntry.modelData.by : "") + (ssEntry.modelData.duration ? (" · " + Model.duration(ssEntry.modelData.duration)) : "")
                    elide: Text.ElideRight
                    font.pixelSize: Style.font.caption
                    opacity: 0.72
                  }
                }
                Ui.Button {
                  iconText: "󰐊"
                  text: "Play"
                  focusable: true
                  enabled: !sonoraBridge.busy
                  onClicked: root.sonoraAction("play_link", ssEntry.modelData.link)
                }
                Ui.Button {
                  text: "Next"
                  tooltipText: "Play right after current track"
                  focusable: true
                  enabled: !sonoraBridge.busy
                  onClicked: root.sonoraAction("play_next_link", ssEntry.modelData.link)
                }
                Ui.Button {
                  iconText: "󰐕"
                  text: "Queue"
                  focusable: true
                  enabled: !sonoraBridge.busy
                  onClicked: root.sonoraAction("add_link", ssEntry.modelData.link)
                }
              }
              TapHandler {
                onTapped: { sonoraSearchList.currentIndex = ssEntry.index; sonoraSearchList.forceActiveFocus(); }
                onDoubleTapped: root.sonoraAction("play_link", ssEntry.modelData.link)
              }
            }

            MusicText {
              anchors.centerIn: parent
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.Wrap
              visible: sonoraSearchList.count === 0
              text: sonoraBridge.busy ? "Searching Sonora…" : "Type a track, artist, album, or playlist and press Enter."
              opacity: 0.65
            }
          }
        }

        // --- Sonora Lyrics Tab ---
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(6)
          visible: sonoraBridge.connected && root.sonoraTab === "lyrics"

          RowLayout {
            Layout.fillWidth: true
            MusicText {
              Layout.fillWidth: true
              font.pixelSize: Style.font.bodySmall
              opacity: 0.75
              text: {
                var l = sonoraBridge.lyricsData || {};
                if (l.state === "ready") return (l.synced ? "Synced lyrics" : "Plain lyrics") + (l.source ? (" · " + l.source) : "");
                if (l.state === "instrumental") return "Instrumental track";
                if (l.state === "loading") return "Loading lyrics…";
                if (l.state === "disabled") return "Lyrics disabled in Sonora settings";
                if (l.state === "missing") return "No lyrics found for this track";
                return "No active track lyrics";
              }
            }
          }

          ListView {
            id: lyricsList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Style.space(60)
            clip: true
            spacing: Style.space(4)
            model: (sonoraBridge.lyricsData && Array.isArray(sonoraBridge.lyricsData.lines)) ? sonoraBridge.lyricsData.lines : []
            delegate: Rectangle {
              required property var modelData
              readonly property var curLine: sonoraBridge.lyricsData ? sonoraBridge.lyricsData.current : null
              readonly property bool isCurrent: !!curLine && modelData.text === curLine.text && modelData.start_ms === curLine.start_ms
              width: ListView.view.width
              height: lyricCol.implicitHeight + Style.space(10)
              radius: Style.cornerRadius
              color: isCurrent ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent) : "transparent"

              ColumnLayout {
                id: lyricCol
                anchors.fill: parent
                anchors.margins: Style.space(5)
                spacing: Style.space(2)
                MusicText {
                  Layout.fillWidth: true
                  wrapMode: Text.Wrap
                  text: modelData.text || "♪"
                  font.bold: isCurrent
                  color: isCurrent ? Palette.Color.accent : Palette.Color.foreground
                  opacity: isCurrent ? 1.0 : 0.75
                }
                MusicText {
                  Layout.fillWidth: true
                  wrapMode: Text.Wrap
                  visible: !!modelData.romanized && modelData.romanized !== ""
                  text: modelData.romanized || ""
                  font.pixelSize: Style.font.caption
                  opacity: 0.65
                }
              }
            }

            MusicText {
              anchors.centerIn: parent
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.Wrap
              visible: lyricsList.count === 0
              text: "Play a track in Sonora and click Refresh to view lyrics."
              opacity: 0.65
            }
          }
        }

        // --- Sonora Providers Tab ---
        ListView {
          id: sonoraProvidersList
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.minimumHeight: Style.space(60)
          visible: sonoraBridge.connected && root.sonoraTab === "providers"
          clip: true
          spacing: Style.space(6)
          model: sonoraBridge.providers

          delegate: Rectangle {
            required property var modelData
            width: ListView.view.width
            height: Style.space(52)
            radius: Style.cornerRadius
            color: modelData.current
              ? Style.selectedFillFor(Palette.Color.foreground, Palette.Color.accent)
              : Style.normalFillFor(Palette.Color.foreground, Palette.Color.accent)

            RowLayout {
              anchors.fill: parent
              anchors.margins: Style.space(8)
              spacing: Style.space(10)

              ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                MusicText {
                  text: String(modelData.slug || "").toUpperCase()
                  font.bold: true
                }
                MusicText {
                  text: modelData.current ? "Active provider" : (modelData.stored ? "Account signed in" : "No stored account (sign in inside Sonora)")
                  font.pixelSize: Style.font.caption
                  opacity: 0.75
                }
              }
              Ui.Button {
                text: modelData.current ? "Active" : "Switch"
                selected: modelData.current
                focusable: true
                enabled: !modelData.current && modelData.stored && !sonoraBridge.busy
                onClicked: sonoraBridge.request("switch_provider", { slug: modelData.slug })
              }
            }
          }

          MusicText {
            anchors.centerIn: parent
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: sonoraProvidersList.count === 0
            text: "No Sonora providers reported."
            opacity: 0.65
          }
        }
      }

      // --- Footer Shortcuts ---
      MusicText {
        text: root.provider === "spotify"
          ? "Ctrl+1/2 provider · Ctrl+L playlists · Ctrl+Q queue · Ctrl+R refresh · Ctrl+F filter · Enter open/play · Q queue · Esc close"
          : "Ctrl+1/2 provider · Ctrl+Q queue · Ctrl+S search · Ctrl+L lyrics · Ctrl+P providers · Ctrl+R refresh · Enter play · Q queue"
        Layout.fillWidth: true
        elide: Text.ElideRight
        font.pixelSize: Style.font.caption
        opacity: 0.6
      }
    }
  }

  component MusicText: Text {
    textFormat: Text.PlainText
    color: Palette.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }
}
