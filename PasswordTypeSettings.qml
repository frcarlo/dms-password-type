import QtQuick
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "passwordType"

    function tr(s) {
        return I18n.trFor("passwordType", s);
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
        description: root.tr("Automatic uses ydotool in remote desktops and VMs (FreeRDP, Remmina, virt-viewer, …) and wtype everywhere else. wtype alone sends garbage like \"1234567890-=qwer\" to remote desktops.")
        options: [
            { label: root.tr("Automatic"), value: "auto" },
            { label: "wtype", value: "wtype" },
            { label: "ydotool", value: "ydotool" }
        ]
        defaultValue: "auto"
    }

    SelectionSetting {
        settingKey: "targetLayout"
        label: root.tr("Keyboard layout of the target")
        description: root.tr("For ydotool: the layout the remote session or VM uses, so that e.g. y/z and special characters come out right.")
        options: [
            { label: root.tr("German"), value: "de" },
            { label: root.tr("English (US)"), value: "us" }
        ]
        defaultValue: "de"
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

    // --- Extra fields ---
    StringSetting {
        settingKey: "customFields"
        label: root.tr("Extra fields")
        description: root.tr("Comma-separated names of further fields to type or copy per login, e.g. custom fields in Bitwarden or fields in 1Password. Case, spaces and hyphens don't matter (\"E-Mail\" = \"email\").")
        placeholder: root.tr("E-Mail, Customer number")
        defaultValue: ""
    }

    SliderSetting {
        id: clipboardClear
        settingKey: "clipboardClear"
        label: root.tr("Clear clipboard after") + ": " + (clipboardClear.value === 0 ? root.tr("off") : clipboardClear.value + " s")
        description: root.tr("Copied values are removed from the clipboard after this long, unless something else was copied in between.")
        defaultValue: 30
        minimum: 0
        maximum: 300
        unit: "s"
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
