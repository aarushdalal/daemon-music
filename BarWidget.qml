import QtQuick
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.Ui
import "ProviderModel.js" as Model

BarIconButton {
  id: root

  property string iconMarkup: ""
  readonly property var players: Mpris.players ? Mpris.players.values : []
  readonly property var spotifyPlayer: Model.findPlayer(players, Model.EXACT_BUS.spotify)
  readonly property var sonoraPlayer: Model.findPlayer(players, Model.EXACT_BUS.sonora)
  readonly property var activePlayer: {
    if (spotifyPlayer && spotifyPlayer.isPlaying) return spotifyPlayer;
    if (sonoraPlayer && sonoraPlayer.isPlaying) return sonoraPlayer;
    return spotifyPlayer || sonoraPlayer || null;
  }
  readonly property bool isPlaying: !!(activePlayer && activePlayer.isPlaying)

  active: isPlaying
  useActiveColor: true
  tooltipText: {
    if (activePlayer && activePlayer.trackTitle) {
      var who = activePlayer.dbusName === Model.EXACT_BUS.sonora ? "Sonora" : "Spotify";
      var artist = activePlayer.trackArtist ? (" — " + activePlayer.trackArtist) : "";
      var state = activePlayer.isPlaying ? "Playing" : "Paused";
      return who + " (" + state + "): " + activePlayer.trackTitle + artist + "\nLeft: Panel · Right: Play/Pause · Middle: Next";
    }
    return "DAEMON Music · Super+M\nLeft: Panel · Right: Play/Pause · Middle: Next";
  }

  onPressed: function(button) {
    if (button === Qt.LeftButton && root.bar && root.bar.shell) {
      root.bar.shell.toggle("daemon0.music", "{}");
    } else if (button === Qt.RightButton && root.activePlayer) {
      if (root.activePlayer.isPlaying && root.activePlayer.canPause) root.activePlayer.pause();
      else if (!root.activePlayer.isPlaying && root.activePlayer.canPlay) root.activePlayer.play();
    } else if (button === Qt.MiddleButton && root.activePlayer && root.activePlayer.canGoNext) {
      root.activePlayer.next();
    }
  }

  FileView {
    id: iconFile
    path: decodeURIComponent(String(Qt.resolvedUrl("icons/daemon-music.svg")).replace(/^file:\/\//, ""))
    printErrors: false
    onLoaded: root.iconMarkup = text()
  }

  iconComponent: Component {
    Image {
      anchors.fill: parent
      source: root.iconMarkup ? "data:image/svg+xml," + encodeURIComponent(root.iconMarkup.replace(/#FFFFFF/g, String(root.active ? root.activeColor : root.foreground))) : ""
      fillMode: Image.PreserveAspectFit
      sourceSize.width: Math.round(width * 2)
      sourceSize.height: Math.round(height * 2)
    }
  }
}
