// Steam on macOS accepts these managed settings as ordinary game arguments.
(o, id, wrapped) => {
    const key = "(?:SMM_HADRON_(?:HUD|SCROLL|SCALE|VSYNC)|SMM_BRIDGEPLAY_(?:HUD|RETINA|BACKEND)|SMM_PROTIUM_(?:HUD|RETINA|OVERLAY|NOFSYNC|NOCACHE|HID|NOSDL|NOSTATS))";
    const setting = new RegExp("^(" + key + ")=(1|off|on|all|game|auto|dxmt|dxvk|1\\.5|1\\.72|2\\.0|3\\.0)$");
    const old = new RegExp("^\\s*(?:(?:/usr/bin/)?env\\s+)?((?:" + key + "=[\\w.]+\\s+)*)%command%(?:\\s+|$)", "i").exec(o);
    if (/%command%/i.test(o) && !old) return wrapped;

    const before = old ? old[1].trim().split(/\s+/).filter(Boolean) : [];
    if (before.some(word => !setting.test(word))) return wrapped;
    const raw = old ? o.slice(old[0].length) : o;
    const words = raw.match(/(?:\\[\s\S]|"(?:\\[\s\S]|[^"\\])*"|'[^']*'|[^\s"'\\])+|\s+|[\s\S]/g) || [];
    const values = new Map();
    const other = [];
    function consume(word) {
        const match = setting.exec(word);
        if (!match) return false;
        values.set(match[1], match[2]);
        return true;
    }
    before.forEach(consume);
    for (let i = 0; i < words.length; i++) {
        if (consume(words[i])) {
            if (i + 1 < words.length && /^\s+$/.test(words[i + 1])) i++;
        } else {
            other.push(words[i]);
        }
    }
    return {
        g: k => values.get(k) || "",
        k: Array.from(values.keys()),
        s(pairs) {
            for (const [k, v] of pairs) {
                if (v && setting.test(k + "=" + v)) values.set(k, v);
                else if (!v) values.delete(k);
            }
            const settings = Array.from(values, ([k, v]) => k + "=" + v).join(" ");
            const args = other.join("").trim();
            SteamClient.Apps.SetAppLaunchOptions(id, [settings, args].filter(Boolean).join(" "));
        }
    };
}
