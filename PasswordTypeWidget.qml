import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets as DCommon
import qs.Modules.Plugins

// Password manager in the bar: pick a login from Bitwarden and/or 1Password,
// the widget types it as keystrokes into the window that had focus before
// (e.g. an RDP session without clipboard). All vault access goes through
// scripts/vault-helper; secrets never reach QML.
PluginComponent {
    id: root

    readonly property string pid: "passwordType"
    readonly property string helper: Qt.resolvedUrl("scripts/vault-helper").toString().replace(/^file:\/\//, "")

    // --- Settings -------------------------------------------------------------
    readonly property bool bwEnabled: pluginData.enableBitwarden ?? true
    readonly property bool opEnabled: pluginData.enableOnePassword ?? true
    readonly property string backend: pluginData.backend ?? "auto"
    readonly property string targetLayout: pluginData.targetLayout ?? "de"
    readonly property int keyDelay: pluginData.keyDelay ?? 15
    readonly property int typeDelay: pluginData.typeDelay ?? 800
    readonly property bool pressEnter: pluginData.pressEnter ?? false
    readonly property int autoLockMinutes: pluginData.autoLockMinutes ?? 60
    readonly property int clipboardClear: pluginData.clipboardClear ?? 30
    // Extra fields to offer per login, e.g. "E-Mail, Customer number"
    readonly property var customFields: {
        const seen = new Set();
        return String(pluginData.customFields ?? "").split(",").map(f => f.trim())
            .filter(f => f !== "" && !seen.has(norm(f)) && seen.add(norm(f)));
    }

    readonly property var providerNames: ({ "bw": "Bitwarden", "op": "1Password" })
    readonly property var providerTags: ({ "bw": "BW", "op": "1P" })
    readonly property var enabledProviders: [bwEnabled ? "bw" : "", opEnabled ? "op" : ""].filter(p => p !== "")

    // --- State (per provider; objects are replaced so bindings update) ---------
    // state: unknown | locked | unlocked | unauthenticated | missing | error
    property var pstate: ({ "bw": "unknown", "op": "unknown" })
    property var pitems: ({ "bw": [], "op": [] })
    property var pbusy: ({ "bw": false, "op": false })
    // 1Password is loaded once automatically per lock cycle; after that only by button,
    // so a cancelled unlock prompt does not come back on every open.
    property bool opAutoTried: false
    property string errorText: ""
    property string query: ""
    // Field names per login ("src:id" -> [names]) for logins whose list entry has
    // none (1Password), loaded when the row is expanded. Kept apart from the items
    // so that loading them does not reset the list.
    property var pfields: ({})

    readonly property var items: enabledProviders.reduce((all, p) => all.concat(pitems[p]), [])
    readonly property bool anyUnlocked: enabledProviders.some(p => pstate[p] === "unlocked")
    readonly property bool anyBusy: enabledProviders.some(p => pbusy[p])
    readonly property bool mixed: enabledProviders.filter(p => pstate[p] === "unlocked").length > 1

    // Favorites first, then by name; the search keeps that order.
    readonly property var filtered: {
        const q = query.trim().toLowerCase();
        const hits = q === "" ? items.slice()
            : items.filter(i => i.name.toLowerCase().includes(q)
                              || i.user.toLowerCase().includes(q)
                              || i.uri.toLowerCase().includes(q));
        return hits.sort((a, b) => (b.fav - a.fav)
                                   || a.name.localeCompare(b.name, undefined, { sensitivity: "base" }));
    }
    readonly property int favoriteCount: items.filter(i => i.fav).length

    function tr(s) {
        return I18n.trFor(pid, s);
    }

    function setIn(obj, key, value) {
        const copy = Object.assign({}, obj);
        copy[key] = value;
        return copy;
    }
    function setState(p, s) { pstate = setIn(pstate, p, s); }
    function setBusy(p, b) { pbusy = setIn(pbusy, p, b); }
    function setItems(p, list) { pitems = setIn(pitems, p, list); }

    function key(item) { return item.src + ":" + item.id; }

    // Same rule as in vault-helper: no case, spaces, "-", "_", "." or ":"
    function norm(name) { return String(name).toLowerCase().replace(/[\s_.:-]/g, ""); }

    // The configured fields this login has, in configured order;
    // null while unknown (1Password before the row was expanded).
    function fieldsOf(item) {
        const names = item.fields ?? pfields[key(item)];
        if (!names)
            return null;
        const have = names.map(norm);
        return customFields.filter(f => have.includes(norm(f)));
    }

    function loadFields(item) {
        const k = key(item);
        if (customFields.length === 0 || item.fields || pfields[k] !== undefined)
            return;
        pfields = setIn(pfields, k, null); // loading
        run(item.src, ["fields", item.id], (code, out) => {
            let names = [];
            try {
                names = code === 0 ? JSON.parse(out) : [];
            } catch (e) {}
            pfields = setIn(pfields, k, names);
        });
    }

    // --- Running the helper ------------------------------------------------------
    Component {
        id: procComponent

        Process {
            id: proc
            property var callback: null
            stdout: StdioCollector { id: out }
            stderr: StdioCollector { id: err }
            onExited: function(exitCode) {
                if (proc.callback)
                    proc.callback(exitCode, out.text, err.text.trim());
                proc.destroy();
            }
        }
    }

    // run("bw", ["list"], (code, stdout, stderr) => ..., { ENV: "x" })
    function run(provider, args, callback, env) {
        const proc = procComponent.createObject(root, {
            command: ["bash", helper, provider].concat(args),
            environment: env ?? {},
            callback: callback ?? null
        });
        proc.running = true;
    }

    // --- Actions -------------------------------------------------------------------
    // interactive: the user opened the popout, so 1Password may show its unlock prompt
    function refreshStatus(interactive) {
        for (const p of enabledProviders) {
            if (pstate[p] === "unlocked")
                continue;
            run(p, ["status"], (code, out) => {
                const s = out.trim() || "error";
                if (s === "unlocked") {
                    setState(p, s);
                    if (pitems[p].length === 0)
                        loadItems(p);
                } else if (p === "op" && s === "locked" && interactive && !opAutoTried) {
                    opAutoTried = true;
                    loadItems("op");
                } else {
                    setState(p, s);
                }
            });
        }
    }

    function loadItems(p) {
        if (pbusy[p])
            return;
        setBusy(p, true);
        run(p, ["list"], (code, out, err) => {
            setBusy(p, false);
            let list = null;
            if (code === 0) {
                try {
                    list = JSON.parse(out).map(i => Object.assign(i, { src: p }));
                } catch (e) {
                    list = null;
                }
            }
            if (list === null) {
                setItems(p, []);
                setState(p, "locked");
                if (p === "bw")
                    errorText = tr(err || "Could not read the vault.");
                return;
            }
            setItems(p, list);
            setState(p, "unlocked");
            touch();
        });
    }

    function unlock(p, password) {
        errorText = "";
        if (p === "op") {
            loadItems("op"); // opens the 1Password app prompt
            return;
        }
        if (!password || pbusy.bw)
            return;
        setBusy("bw", true);
        run("bw", ["unlock"], (code, out, err) => {
            setBusy("bw", false);
            if (code === 0)
                loadItems("bw");
            else
                errorText = tr(err || "Wrong master password.");
        }, { "VH_MP": password });
    }

    function lock() {
        for (const p of enabledProviders) {
            setItems(p, []);
            if (pstate[p] === "unlocked")
                setState(p, "locked");
            run(p, ["lock"]);
        }
        opAutoTried = true;
        query = "";
        pfields = {};
        autoLock.stop();
    }

    function sync() {
        errorText = "";
        for (const p of enabledProviders) {
            if (pstate[p] !== "unlocked")
                continue;
            setBusy(p, true);
            pfields = {};
            run(p, ["sync"], code => {
                setBusy(p, false);
                if (code !== 0)
                    errorText = tr("Sync failed.");
                loadItems(p);
            });
        }
    }

    function setFav(item, value) {
        const list = pitems[item.src].map(i => i.id === item.id ? Object.assign({}, i, { fav: value }) : i);
        setItems(item.src, list);
    }

    // Toggles the favorite flag in the password manager itself, so it syncs to
    // its other apps. The list updates at once and is reverted if saving fails.
    function toggleFavorite(item) {
        if (!item)
            return;
        const value = !item.fav;
        setFav(item, value);
        run(item.src, ["favorite", item.id, String(value)], code => {
            if (code !== 0) {
                setFav(item, !value);
                errorText = tr("Could not save the favorite.");
            }
        });
    }

    // field: password | username | totp | login (username, Tab, password)
    //        | logintotp (username, Tab, password, Tab, 2FA code)
    function typeItem(item, field, closeFn) {
        if (!item)
            return;
        if (closeFn)
            closeFn();
        // A child process of the shell, not execDetached: the 1Password app checks
        // the caller's process and drops detached ones ("InvalidClientInfo",
        // op: "connection reset"). The helper reports errors itself via notify-send.
        run(item.src, ["type", item.id, field, backend, String(keyDelay), String(typeDelay),
                       String(pressEnter), targetLayout]);
        touch();
    }

    // Copies a field (password | username | field:NAME) to the clipboard; the helper clears it again
    // after clipboardClear seconds and reports via notification.
    function copyItem(item, field, closeFn) {
        if (!item)
            return;
        if (closeFn)
            closeFn();
        run(item.src, ["copy", item.id, field, String(clipboardClear)]);
        touch();
    }

    function touch() {
        if (autoLockMinutes > 0)
            autoLock.restart();
    }

    Timer {
        id: autoLock
        interval: Math.max(1, root.autoLockMinutes) * 60000
        onTriggered: root.lock()
    }

    Component.onCompleted: refreshStatus(false)

    onEnabledProvidersChanged: refreshStatus(false)

    pillRightClickAction: function() {
        root.lock();
    }

    popoutWidth: 440

    // --- Bar ------------------------------------------------------------------
    horizontalBarPill: Component {
        DCommon.DIcon {
            name: root.anyUnlocked ? "key" : "lock"
            size: Theme.iconSize - 6
            color: root.anyUnlocked ? Theme.primary : Theme.surfaceText
        }
    }

    verticalBarPill: Component {
        DCommon.DIcon {
            name: root.anyUnlocked ? "key" : "lock"
            size: Theme.iconSize - 6
            color: root.anyUnlocked ? Theme.primary : Theme.surfaceText
        }
    }

    // --- Popout ---------------------------------------------------------------
    popoutContent: Component {
        Item {
            id: popout

            property var parentPopout: null
            property var closePopout: null

            implicitHeight: content.implicitHeight

            // Keyboard selection in the list; reset to the top whenever the list changes.
            property int selected: 0
            // "src:id" of the row whose fields (username, password, extra fields) are shown
            property string expanded: ""

            function toggleFields(item) {
                if (!item)
                    return;
                const k = root.key(item);
                expanded = expanded === k ? "" : k;
                if (expanded !== "") {
                    root.loadFields(item);
                    Qt.callLater(() => list.positionViewAtIndex(selected, ListView.Contain));
                }
            }

            // Ctrl+1…9 types, Ctrl+Shift+1…9 copies the n-th configured field.
            // Uses the key position (scan code), since Shift+1 is "!" on most layouts.
            function fieldShortcut(event) {
                if (!(event.modifiers & Qt.ControlModifier) || (event.modifiers & Qt.AltModifier))
                    return false;
                let n = event.nativeScanCode - 9; // xkb keycodes 10…18 = keys 1…9
                if (n < 1 || n > 9)
                    n = event.key >= Qt.Key_1 && event.key <= Qt.Key_9 ? event.key - Qt.Key_0 : 0;
                if (n < 1 || n > root.customFields.length)
                    return false;
                const field = "field:" + root.customFields[n - 1];
                if (event.modifiers & Qt.ShiftModifier)
                    root.copyItem(root.filtered[selected], field, popout.closePopout);
                else
                    root.typeItem(root.filtered[selected], field, popout.closePopout);
                return true;
            }

            function select(i) {
                const n = root.filtered.length;
                if (n === 0)
                    return;
                selected = Math.max(0, Math.min(n - 1, i));
                list.positionViewAtIndex(selected, ListView.Contain);
            }

            // Enter: password · Shift: username, Tab, password · Shift+Alt: same + Tab, 2FA code
            // Ctrl: username · Alt: 2FA code
            function typeSelected(modifiers) {
                const shiftAlt = Qt.ShiftModifier | Qt.AltModifier;
                const field = (modifiers & shiftAlt) === shiftAlt ? "logintotp"
                            : (modifiers & Qt.ShiftModifier) ? "login"
                            : (modifiers & Qt.ControlModifier) ? "username"
                            : (modifiers & Qt.AltModifier) ? "totp"
                            : "password";
                root.typeItem(root.filtered[selected], field, popout.closePopout);
            }

            Connections {
                target: root
                function onFilteredChanged() {
                    popout.selected = 0;
                    list.positionViewAtBeginning();
                }
            }

            // Receives the keys the search field forwards (keyForwardTargets).
            Item {
                id: listKeys
                Keys.onPressed: event => {
                    switch (event.key) {
                    case Qt.Key_Down:
                        popout.select(popout.selected + 1);
                        break;
                    case Qt.Key_Up:
                        popout.select(popout.selected - 1);
                        break;
                    case Qt.Key_PageDown:
                        popout.select(popout.selected + 5);
                        break;
                    case Qt.Key_PageUp:
                        popout.select(popout.selected - 5);
                        break;
                    case Qt.Key_Return:
                    case Qt.Key_Enter:
                        popout.typeSelected(event.modifiers);
                        break;
                    case Qt.Key_Tab:
                        popout.toggleFields(root.filtered[popout.selected]);
                        break;
                    // Ctrl+C password, Ctrl+B username, Ctrl+T 2FA code, as in KeePassXC
                    case Qt.Key_C:
                    case Qt.Key_B:
                    case Qt.Key_T:
                        if ((event.modifiers & (Qt.ControlModifier | Qt.ShiftModifier | Qt.AltModifier)) !== Qt.ControlModifier)
                            return;
                        root.copyItem(root.filtered[popout.selected],
                                      event.key === Qt.Key_C ? "password" : event.key === Qt.Key_B ? "username" : "totp",
                                      popout.closePopout);
                        break;
                    default:
                        if (!popout.fieldShortcut(event))
                            return; // everything else goes on to the search field
                    }
                    event.accepted = true;
                }
            }

            function focusField() {
                if (root.anyUnlocked)
                    searchField.forceActiveFocus();
                else if (root.bwEnabled && root.pstate.bw === "locked")
                    passwordField.forceActiveFocus();
            }

            // DMS hands focus to its popout container with Qt.callLater after
            // "opened", and the surface only gets the keyboard a moment later
            // (noticeable when opened by shortcut). So keep focusing the field
            // for a short while until it really has the focus.
            Timer {
                id: refocus
                property int tries: 0
                interval: 50
                repeat: true
                onTriggered: {
                    const field = root.anyUnlocked ? searchField
                                : (root.bwEnabled && root.pstate.bw === "locked") ? passwordField : null;
                    if (!field || !popout.parentPopout?.shouldBeVisible || field.inputFocused || ++tries > 20) {
                        stop();
                        return;
                    }
                    popout.focusField();
                }
            }

            Connections {
                target: popout.parentPopout
                function onOpened() {
                    root.errorText = "";
                    root.refreshStatus(true);
                    popout.focusField();
                    refocus.tries = 0;
                    refocus.restart();
                }
            }

            Connections {
                target: root
                function onAnyUnlockedChanged() {
                    Qt.callLater(popout.focusField);
                }
            }

            Column {
                id: content
                width: parent.width
                spacing: Theme.spacingM

                // Header
                Item {
                    width: parent.width
                    height: 40

                    DCommon.DIcon {
                        id: headIcon
                        name: root.anyUnlocked ? "key" : "lock"
                        size: Theme.iconSize + 4
                        color: Theme.primary
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Column {
                        anchors.left: headIcon.right
                        anchors.leftMargin: Theme.spacingM
                        anchors.right: headButtons.left
                        anchors.verticalCenter: parent.verticalCenter

                        StyledText {
                            width: parent.width
                            elide: Text.ElideRight
                            text: root.enabledProviders.map(p => root.providerNames[p]).join(" & ") || root.tr("Passwords")
                            font.pixelSize: Theme.fontSizeLarge
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            width: parent.width
                            elide: Text.ElideRight
                            text: root.anyBusy ? root.tr("Working…")
                                  : root.anyUnlocked ? root.tr("%1 logins").arg(root.items.length)
                                                       + (root.favoriteCount > 0 ? " · " + root.tr("%1 favorites").arg(root.favoriteCount) : "")
                                  : root.enabledProviders.length === 0 ? root.tr("No password manager enabled")
                                  : root.tr("Locked")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }
                    }

                    Row {
                        id: headButtons
                        visible: root.anyUnlocked
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spacingXS

                        DCommon.DActionButton {
                            iconName: "sync"
                            tooltipText: root.tr("Sync vault")
                            onClicked: root.sync()
                        }
                        DCommon.DActionButton {
                            iconName: "lock"
                            tooltipText: root.tr("Lock")
                            onClicked: {
                                root.lock();
                                if (popout.closePopout)
                                    popout.closePopout();
                            }
                        }
                    }
                }

                // --- Bitwarden: setup hint or master password ---
                StyledText {
                    visible: root.bwEnabled && ["unauthenticated", "missing", "error"].includes(root.pstate.bw)
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: root.pstate.bw === "missing"
                          ? root.tr("Bitwarden: the CLI (bw) is not installed.")
                          : root.tr("Bitwarden: the CLI is not logged in. Run \"bw login\" once in a terminal.")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                }

                Column {
                    visible: root.bwEnabled && root.pstate.bw === "locked"
                    width: parent.width
                    spacing: Theme.spacingS

                    DCommon.DTextField {
                        id: passwordField
                        width: parent.width
                        echoMode: TextInput.Password
                        // Fonts like JetBrains Mono draw "!=" as "≠", "->" as an arrow...:
                        // the revealed password must show the characters as typed.
                        font.features: { "calt": 0, "liga": 0 }
                        showPasswordToggle: true
                        leftIconName: "password"
                        placeholderText: root.tr("Bitwarden master password")
                        busy: root.pbusy.bw
                        isError: root.errorText !== ""
                        onAccepted: {
                            root.unlock("bw", text);
                            text = "";
                        }
                    }

                    DCommon.DButton {
                        text: root.tr("Unlock Bitwarden")
                        enabled: !root.pbusy.bw
                        anchors.right: parent.right
                        onClicked: {
                            root.unlock("bw", passwordField.text);
                            passwordField.text = "";
                        }
                    }
                }

                // --- 1Password: setup hint or unlock via app ---
                StyledText {
                    visible: root.opEnabled && ["unauthenticated", "missing", "error"].includes(root.pstate.op)
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: root.pstate.op === "missing"
                          ? root.tr("1Password: the CLI (op) is not installed.")
                          : root.tr("1Password: turn on \"Integrate with 1Password CLI\" in the app under Settings > Developer.")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                }

                Item {
                    visible: root.opEnabled && root.pstate.op === "locked"
                    width: parent.width
                    height: 40

                    StyledText {
                        anchors.left: parent.left
                        anchors.right: opButton.left
                        anchors.rightMargin: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        wrapMode: Text.WordWrap
                        text: root.pbusy.op ? root.tr("Waiting for the 1Password app…")
                                            : root.tr("1Password is locked.")
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                    }

                    DCommon.DButton {
                        id: opButton
                        text: root.tr("Unlock 1Password")
                        enabled: !root.pbusy.op
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        onClicked: root.unlock("op")
                    }
                }

                StyledText {
                    visible: root.errorText !== ""
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: root.errorText
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.error
                }

                // --- Search + list ---
                DCommon.DTextField {
                    id: searchField
                    visible: root.anyUnlocked
                    width: parent.width
                    leftIconName: "search"
                    font.features: { "calt": 0, "liga": 0 }
                    showClearButton: true
                    placeholderText: root.tr("Search…")
                    text: root.query
                    onTextEdited: root.query = text
                    onCleared: root.query = ""
                    // Arrows and Enter go to the list, see listKeys
                    keyForwardTargets: [listKeys]
                }

                ListView {
                    id: list
                    visible: root.anyUnlocked
                    width: parent.width
                    height: Math.min(contentHeight, 380)
                    clip: true
                    spacing: 2
                    model: root.filtered
                    boundsBehavior: Flickable.StopAtBounds

                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        required property int index

                        width: list.width
                        height: main.height + (fieldBox.visible ? fieldBox.height + Theme.spacingXS : 0)
                        radius: Theme.cornerRadius
                        readonly property bool isSelected: index === popout.selected
                        readonly property bool isExpanded: popout.expanded === root.key(modelData)
                        // null: unknown yet (1Password), [] none of the configured fields
                        readonly property var fields: root.customFields.length > 0 ? root.fieldsOf(modelData) : []
                        // Lines of the expanded row: username, password, 2FA code, then the extra fields
                        readonly property var entries: {
                            const e = [];
                            if (modelData.user !== "")
                                e.push({ label: root.tr("Username"), field: "username", typeKey: "Ctrl+Enter", copyKey: "Ctrl+B" });
                            e.push({ label: root.tr("Password"), field: "password", typeKey: "Enter", copyKey: "Ctrl+C" });
                            // totp: false = none (Bitwarden), null = unknown (1Password)
                            if (modelData.totp !== false)
                                e.push({ label: root.tr("2FA code"), field: "totp", typeKey: "Alt+Enter", copyKey: "Ctrl+T" });
                            for (const f of fields ?? []) {
                                const n = root.customFields.indexOf(f) + 1;
                                e.push({ label: f, field: "field:" + f,
                                         typeKey: n <= 9 ? "Ctrl+" + n : "", copyKey: n <= 9 ? "Ctrl+Shift+" + n : "" });
                            }
                            return e;
                        }

                        color: isSelected ? Theme.primaryHover
                               : rowArea.containsMouse ? Theme.surfaceContainerHigh
                               : "transparent"

                        Item {
                            id: main
                            width: parent.width
                            height: 52

                            MouseArea {
                                id: rowArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.typeItem(row.modelData, "password", popout.closePopout)
                            }

                            // Favorite star: filled for favorites, faint outline otherwise
                            DCommon.DActionButton {
                                id: star
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.spacingXS
                                anchors.verticalCenter: parent.verticalCenter
                                iconName: "star"
                                iconFilled: row.modelData.fav
                                iconColor: row.modelData.fav ? Theme.primary : Theme.surfaceVariantText
                                opacity: row.modelData.fav || rowArea.containsMouse ? 1 : 0.45
                                tooltipText: row.modelData.fav ? root.tr("Remove from favorites") : root.tr("Add to favorites")
                                onClicked: root.toggleFavorite(row.modelData)
                            }

                            Column {
                                anchors.left: star.right
                                anchors.leftMargin: Theme.spacingXS
                                anchors.right: actions.left
                                anchors.rightMargin: Theme.spacingS
                                anchors.verticalCenter: parent.verticalCenter

                                Row {
                                    width: parent.width
                                    spacing: Theme.spacingXS

                                    // Source tag, only when both managers are unlocked
                                    Rectangle {
                                        id: tag
                                        visible: root.mixed
                                        width: tagText.implicitWidth + 8
                                        height: tagText.implicitHeight + 2
                                        radius: 4
                                        anchors.verticalCenter: parent.verticalCenter
                                        color: row.modelData.src === "op" ? Theme.secondaryContainer : Theme.primaryContainer

                                        StyledText {
                                            id: tagText
                                            anchors.centerIn: parent
                                            text: root.providerTags[row.modelData.src]
                                            font.pixelSize: Theme.fontSizeSmall - 2
                                            font.weight: Font.Bold
                                            color: row.modelData.src === "op" ? Theme.onSecondaryContainer : Theme.onPrimaryContainer
                                        }
                                    }

                                    StyledText {
                                        width: parent.width - (tag.visible ? tag.width + parent.spacing : 0)
                                        text: row.modelData.name
                                        elide: Text.ElideRight
                                        wrapMode: Text.NoWrap
                                        maximumLineCount: 1
                                        font.pixelSize: Theme.fontSizeMedium
                                        color: Theme.surfaceText
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }
                                StyledText {
                                    width: parent.width
                                    visible: text !== ""
                                    text: row.modelData.user
                                    elide: Text.ElideRight
                                    wrapMode: Text.NoWrap
                                    maximumLineCount: 1
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                }
                            }

                            Row {
                                id: actions
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.spacingXS
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 0

                                DCommon.DActionButton {
                                    iconName: row.isExpanded ? "expand_less" : "expand_more"
                                    tooltipText: (row.isExpanded ? root.tr("Show less") : root.tr("Show more")) + " (Tab)"
                                    onClicked: {
                                        popout.selected = row.index;
                                        popout.toggleFields(row.modelData);
                                    }
                                }
                                DCommon.DActionButton {
                                    visible: row.modelData.user !== ""
                                    iconName: "person"
                                    tooltipText: root.tr("Type username") + " (Ctrl+Enter)"
                                    onClicked: root.typeItem(row.modelData, "username", popout.closePopout)
                                }
                                DCommon.DActionButton {
                                    visible: row.modelData.user !== ""
                                    iconName: "login"
                                    tooltipText: root.tr("Type username, Tab, password") + " (Shift+Enter)"
                                    onClicked: root.typeItem(row.modelData, "login", popout.closePopout)
                                }
                                DCommon.DActionButton {
                                    visible: row.modelData.user !== "" && row.modelData.totp !== false
                                    iconName: "verified_user"
                                    tooltipText: root.tr("Type username, Tab, password, Tab, 2FA code") + " (Shift+Alt+Enter)"
                                    onClicked: root.typeItem(row.modelData, "logintotp", popout.closePopout)
                                }
                                // totp: true / false for Bitwarden, null (unknown) for 1Password
                                DCommon.DActionButton {
                                    visible: row.modelData.totp !== false
                                    iconName: "pin"
                                    tooltipText: root.tr("Type 2FA code") + " (Alt+Enter)"
                                    onClicked: root.typeItem(row.modelData, "totp", popout.closePopout)
                                }
                                DCommon.DActionButton {
                                    iconName: "keyboard"
                                    tooltipText: root.tr("Type password") + " (Enter)"
                                    onClicked: root.typeItem(row.modelData, "password", popout.closePopout)
                                }
                            }
                        }

                        // Username, password, 2FA code and extra fields: name, type, copy
                        Column {
                            id: fieldBox
                            visible: row.isExpanded
                            anchors.top: main.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: Theme.spacingXL + Theme.spacingL
                            anchors.rightMargin: Theme.spacingXS

                            Repeater {
                                model: row.entries

                                Item {
                                    id: fieldRow
                                    required property var modelData

                                    width: fieldBox.width
                                    height: 32

                                    StyledText {
                                        anchors.left: parent.left
                                        anchors.right: fieldButtons.left
                                        anchors.rightMargin: Theme.spacingS
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: fieldRow.modelData.label
                                        elide: Text.ElideRight
                                        wrapMode: Text.NoWrap
                                        maximumLineCount: 1
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: Theme.surfaceText
                                    }

                                    Row {
                                        id: fieldButtons
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter

                                        DCommon.DActionButton {
                                            iconName: "keyboard"
                                            tooltipText: root.tr("Type %1").arg(fieldRow.modelData.label)
                                                         + (fieldRow.modelData.typeKey ? " (" + fieldRow.modelData.typeKey + ")" : "")
                                            onClicked: root.typeItem(row.modelData, fieldRow.modelData.field, popout.closePopout)
                                        }
                                        DCommon.DActionButton {
                                            iconName: "content_copy"
                                            tooltipText: root.tr("Copy %1").arg(fieldRow.modelData.label)
                                                         + (fieldRow.modelData.copyKey ? " (" + fieldRow.modelData.copyKey + ")" : "")
                                            onClicked: root.copyItem(row.modelData, fieldRow.modelData.field, popout.closePopout)
                                        }
                                    }
                                }
                            }

                            StyledText {
                                visible: row.fields === null
                                height: 32
                                verticalAlignment: Text.AlignVCenter
                                text: root.tr("Loading fields…")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }
                    }
                }

                StyledText {
                    visible: root.anyUnlocked && !root.anyBusy && root.filtered.length === 0
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.tr("No matching login")
                    color: Theme.surfaceVariantText
                }

                // --- Shortcut cheat sheet: one wrapping line of keycap + label pairs per group ---
                Column {
                    id: shortcutHelp
                    visible: root.anyUnlocked && root.filtered.length > 0
                    width: parent.width
                    spacing: Theme.spacingS

                    readonly property string ctrl: root.tr("Ctrl")
                    readonly property var typeKeys: [
                        { keys: "Enter", label: root.tr("Password") },
                        { keys: "Shift+Enter", label: root.tr("User ⇥ password") },
                        { keys: "Shift+Alt+Enter", label: root.tr("User ⇥ password ⇥ 2FA") },
                        { keys: ctrl + "+Enter", label: root.tr("Username") },
                        { keys: "Alt+Enter", label: root.tr("2FA code") }
                    ].concat(root.customFields.length > 0
                             ? [{ keys: ctrl + "+1…9", label: root.tr("Field") }] : [])
                    readonly property var copyKeys: [
                        { keys: ctrl + "+C", label: root.tr("Password") },
                        { keys: ctrl + "+B", label: root.tr("Username") },
                        { keys: ctrl + "+T", label: root.tr("2FA code") }
                    ].concat(root.customFields.length > 0
                             ? [{ keys: ctrl + "+Shift+1…9", label: root.tr("Field") }] : [])

                    component KeyCap: Rectangle {
                        property alias text: capText.text
                        width: capText.implicitWidth + 10
                        height: capText.implicitHeight + 4
                        radius: 4
                        color: Theme.surfaceContainerHigh
                        border.width: 1
                        border.color: Qt.rgba(Theme.surfaceVariantText.r, Theme.surfaceVariantText.g,
                                              Theme.surfaceVariantText.b, 0.25)
                        StyledText {
                            id: capText
                            anchors.centerIn: parent
                            font.pixelSize: Theme.fontSizeSmall - 2
                            color: Theme.surfaceText
                        }
                    }

                    readonly property var navKeys: [
                        { keys: "↑↓", label: root.tr("select") },
                        { keys: "Tab", label: root.tr("more actions") }
                    ]

                    // Width of the widest group title, so all groups line up
                    TextMetrics {
                        id: titleMetrics
                        font.pixelSize: Theme.fontSizeSmall - 1
                        font.weight: Font.Medium
                        text: [root.tr("Type"), root.tr("Copy"), root.tr("Navigate")]
                              .reduce((a, b) => a.length >= b.length ? a : b)
                    }
                    readonly property real titleWidth: titleMetrics.advanceWidth + 4

                    // One line per group: title on the left, then key+label pairs that wrap
                    component ShortcutGroup: Row {
                        id: group
                        property string title
                        property real titleWidth
                        property var entries: []
                        spacing: Theme.spacingS
                        StyledText {
                            width: group.titleWidth
                            height: 20
                            verticalAlignment: Text.AlignVCenter
                            text: group.title
                            font.pixelSize: Theme.fontSizeSmall - 1
                            font.weight: Font.Medium
                            color: Theme.primary
                        }
                        Flow {
                            width: group.width - group.titleWidth - group.spacing
                            spacing: Theme.spacingM
                            Repeater {
                                model: group.entries
                                Row {
                                    required property var modelData
                                    height: 20
                                    spacing: 5
                                    KeyCap {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.keys
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.label
                                        font.pixelSize: Theme.fontSizeSmall - 1
                                        color: Theme.surfaceVariantText
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Qt.rgba(Theme.surfaceVariantText.r, Theme.surfaceVariantText.g,
                                       Theme.surfaceVariantText.b, 0.15)
                    }

                    ShortcutGroup {
                        width: parent.width
                        title: root.tr("Type")
                        titleWidth: shortcutHelp.titleWidth
                        entries: shortcutHelp.typeKeys
                    }
                    ShortcutGroup {
                        width: parent.width
                        title: root.tr("Copy")
                        titleWidth: shortcutHelp.titleWidth
                        entries: shortcutHelp.copyKeys
                    }
                    ShortcutGroup {
                        width: parent.width
                        title: root.tr("Navigate")
                        titleWidth: shortcutHelp.titleWidth
                        entries: shortcutHelp.navKeys
                    }
                }
            }
        }
    }
}
