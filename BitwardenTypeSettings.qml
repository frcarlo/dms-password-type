import QtQuick
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "bitwardenType"

    function tr(s) {
        return I18n.trFor("bitwardenType", s);
    }

    StyledText {
        width: parent.width
        text: root.tr("Password Type")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: root.tr("Types logins as keystrokes into the window you came from, e.g. a remote desktop without clipboard.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    // --- Password managers ---
    ToggleSetting {
        settingKey: "enableBitwarden"
        label: "Bitwarden"
        description: root.tr("Needs the CLI (bw), logged in once with \"bw login\". Unlock with the master password in the popout.")
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "enableOnePassword"
        label: "1Password"
        description: root.tr("Needs the CLI (op) and, in the 1Password app, Settings > Developer > \"Integrate with 1Password CLI\". Unlocking happens in the app.")
        defaultValue: true
    }

    // --- Typing ---
    SelectionSetting {
        settingKey: "backend"
        label: root.tr("Typing tool")
        description: root.tr("wtype works with any keyboard layout. Switch to ydotool only if characters come out wrong; it assumes a US layout.")
        options: [
            { label: "wtype", value: "wtype" },
            { label: "ydotool", value: "ydotool" }
        ]
        defaultValue: "wtype"
    }

    // The slider shows its value only while dragging, so the label carries it.
    SliderSetting {
        id: keyDelay
        settingKey: "keyDelay"
        label: root.tr("Delay between keys") + ": " + keyDelay.value + " ms"
        description: root.tr("Raise it if characters go missing in the remote session.")
        defaultValue: 15
        minimum: 0
        maximum: 100
        unit: "ms"
    }

    SliderSetting {
        id: typeDelay
        settingKey: "typeDelay"
        label: root.tr("Wait before typing") + ": " + (typeDelay.value / 1000).toLocaleString(Qt.locale(), "f", 1) + " s"
        description: root.tr("Time for the focus to return to the target window after the popout closes.")
        defaultValue: 800
        minimum: 200
        maximum: 5000
        unit: "ms"
    }

    ToggleSetting {
        settingKey: "pressEnter"
        label: root.tr("Press Enter after typing")
        description: root.tr("Sends the login form right away.")
        defaultValue: false
    }

    // --- Security ---
    SliderSetting {
        id: autoLock
        settingKey: "autoLockMinutes"
        label: root.tr("Auto-lock") + ": " + (autoLock.value === 0 ? root.tr("off") : autoLock.value + " min")
        description: root.tr("Locks after this long without use. 1Password follows the lock state of its app.")
        defaultValue: 60
        minimum: 0
        maximum: 480
        unit: "min"
    }
}
