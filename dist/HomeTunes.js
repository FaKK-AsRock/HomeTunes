// iTunes-Fernbedienung 1.4.0, Karte fuer Home Assistant. Ablage: /config/www/
// Umlaute stehen als \u-Folgen im Text, damit die Datei reines ASCII bleibt.
const VERSION = "1.4.0";
// Lautsprecher direkt in iTunes (nach dem Koppeln) oder ueber OwnTone
const SPEAKERS = { itunes: /^(.*) AirTunes Speaker$/, owntone: /^OwnTone output \((.*)\)$/ };
const TIMERS = "sensor.itunes_timer";
const SLEEP = "timer.itunes_sleep";
const FADE = "script.itunes_sleep_ausblenden";
const DAYS = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"];
const SLEEP_MINUTES = [15, 30, 45, 60, 90];
// Spieldauer eines Timers, 0 = bis die Playlist endet
const TIMER_MINUTES = [15, 30, 45, 60, 90, 120, 180, 0];
const durationText = (minutes) => (minutes ? `${minutes} min` : "Ohne Ende");
const CSS = `
ha-card{padding:16px;display:grid;gap:16px}
.now{display:flex;gap:14px;align-items:center;min-width:0}
.cover{width:84px;height:84px;border-radius:10px;flex:none;background:var(--secondary-background-color) center/cover;display:grid;place-items:center;color:var(--secondary-text-color)}
.cover ha-icon{--mdc-icon-size:36px}
.text{min-width:0;flex:1}
.text div{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.title{font-size:1.2em;font-weight:600}
.sub{color:var(--secondary-text-color)}
.keys{display:flex;justify-content:center;gap:10px}
button{font:inherit;color:var(--primary-text-color);background:var(--secondary-background-color);border:0;border-radius:10px;cursor:pointer;min-height:44px;padding:0 14px}
button:focus-visible,input:focus-visible{outline:2px solid var(--primary-color);outline-offset:2px}
.keys button{width:52px;padding:0}
.keys .main{background:var(--primary-color);color:var(--text-primary-color,#fff);width:72px}
.on{color:var(--primary-color)}
.row{display:flex;align-items:center;gap:10px;min-height:44px}
.row input[type=range]{flex:1;min-width:0;accent-color:var(--primary-color)}
.pct{width:3.2em;text-align:right;color:var(--secondary-text-color);font-variant-numeric:tabular-nums}
h3{margin:0;font-size:1em;font-weight:600}
input[type=search],input[type=time],select{font:inherit;box-sizing:border-box;min-height:44px;padding:0 12px;border-radius:10px;border:1px solid var(--divider-color);background:var(--card-background-color);color:var(--primary-text-color)}
input[type=search]{width:100%;margin:8px 0}
.lists{max-height:264px;overflow:auto;display:grid;gap:4px}
.lists button{display:flex;justify-content:space-between;align-items:center;text-align:left;background:none;gap:10px}
.lists button.active{background:var(--secondary-background-color);color:var(--primary-color);font-weight:600}
.lists span:first-child{overflow-wrap:anywhere}
.lists span:last-child{color:var(--secondary-text-color);font-weight:400;flex:none;max-width:45%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.seg{display:flex;gap:4px;margin-bottom:8px}
.seg button{flex:1;padding:4px 8px}
.seg .active{background:var(--primary-color);color:var(--text-primary-color,#fff)}
.back{width:100%;text-align:left;font-weight:600;margin-bottom:4px}
.zone button{flex:0 0 40%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;text-align:left}
.zone button.active{background:var(--primary-color);color:var(--text-primary-color,#fff)}
.zone{margin-top:6px}
.zone input:disabled{opacity:.35}
.chips{display:flex;flex-wrap:wrap;gap:6px;margin:6px 0}
.chips .active,.primary{background:var(--primary-color);color:var(--text-primary-color,#fff)}
.timer{display:flex;gap:6px;margin-top:6px}
.timer .open{flex:1;min-width:0;text-align:left;padding:8px 14px;display:grid}
.timer strong{font-size:1.2em;font-variant-numeric:tabular-nums}
.timer .open span{color:var(--secondary-text-color);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.timer.off .open{opacity:.55}
.timer .switch{flex:none;width:64px}
.edit{display:grid;gap:10px;margin-top:8px;padding:12px;border:1px solid var(--divider-color);border-radius:10px}
.edit label{display:grid;gap:4px;min-width:0}
.edit .chips{margin:0}
.edit select{width:100%;min-width:0}
.add{margin-top:8px}
.danger{color:var(--error-color)}
.hint{color:var(--secondary-text-color);margin:4px 0 0}
[hidden]{display:none!important}`;

// "Name (pc)*" und "Name (ts)*" sind dieselbe Playlist in zwei Sortierungen
const SORT = /\s*\((pc|ts)\)/i;
const SORT_TEXT = { pc: "Selten geh\u00f6rte zuerst", ts: "Nach Hinzuf\u00fcgedatum" };
const STARS = /\d\u2605\+?|[\u2605\u2606]{2,}\+?/;
const byName = (a, b) => a.localeCompare(b, "de", { numeric: true });
const plain = (text) => text.replace(/\*+\s*$/, "").trim();

// Nur fuer die Anzeige: Sortiernummer vorne und * hinten weglassen, Sterne getrennt zeigen
const tidy = (text) => {
  const stars = STARS.exec(text)?.[0] || "";
  const short = text.replace(/^\d+(\.\d+)*\.?\s+/, "").replace(STARS, " ").replace(/\*+\s*$/, "").replace(/\s+/g, " ").trim();
  return { text: short || text, stars };
};

const el = (tag, props = {}, ...kids) => {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...kids);
  return node;
};
const icon = (name) => {
  const node = document.createElement("ha-icon");
  node.setAttribute("icon", name);
  return node;
};

// Karten, die gerade auf der Seite stehen. Dann braucht es den schwebenden Knopf nicht.
const VISIBLE = new Set();
const FLOAT_CONFIG = "itunes-fernbedienung-config";
const FLOAT_AFTER_PAUSE = 5 * 60 * 1000;
const FLOAT_CSS = `
:host{--ha-card-border-width:0;--ha-card-box-shadow:none;--ha-card-border-radius:0}
button{font:inherit;border:0;cursor:pointer;display:grid;place-items:center}
button:focus-visible{outline:2px solid var(--primary-text-color);outline-offset:2px}
.open{position:fixed;z-index:5;right:calc(16px + env(safe-area-inset-right));bottom:calc(88px + env(safe-area-inset-bottom));width:56px;height:56px;border-radius:50%;background:var(--primary-color);color:var(--text-primary-color,#fff);box-shadow:0 3px 10px rgba(0,0,0,.35)}
dialog{position:fixed;inset:0 0 0 auto;margin:0;padding:0;border:0;box-sizing:border-box;width:min(100vw,440px);max-width:none;height:100dvh;max-height:none;overflow:auto;overscroll-behavior:contain;background:var(--ha-card-background,var(--card-background-color,#fff));color:var(--primary-text-color);box-shadow:0 0 24px rgba(0,0,0,.4);padding-top:env(safe-area-inset-top);padding-bottom:env(safe-area-inset-bottom)}
dialog::backdrop{background:rgba(0,0,0,.45)}
.bar{position:sticky;top:0;z-index:1;display:flex;justify-content:space-between;align-items:center;padding:4px 4px 4px 16px;font-weight:600;background:inherit}
.bar button{width:48px;height:48px;background:none;color:inherit;border-radius:50%}
[hidden]{display:none!important}`;

class ItunesFernbedienung extends HTMLElement {
  setConfig(config) {
    this._config = { player: "media_player.itunes", playlists: "sensor.itunes_playlists", ...config };
    this._zones = new Map();
    this._touched = new WeakMap();
    this._filter = "";
    this._folder = "";
    this._sort = localStorage.getItem("itunes-fernbedienung-sort") === "ts" ? "ts" : "pc";
    this._build();
    if (this._hass) this._update();
  }

  set hass(hass) {
    this._hass = hass;
    if (this._ui) this._update();
  }

  getCardSize() { return 10; }
  static getStubConfig() { return {}; }

  _call(domain, service, data) {
    return this._hass.callService(domain, service, data).catch((error) => {
      this._ui.message.textContent = `Befehl fehlgeschlagen: ${error.message || error}`;
      this._ui.message.hidden = false;
    });
  }

  _player(service, data = {}) {
    return this._call("media_player", service, { entity_id: this._config.player, ...data });
  }

  _slider(label, send) {
    const input = el("input", { type: "range", min: 0, max: 100, step: 1 });
    input.setAttribute("aria-label", label);
    const pct = el("span", { className: "pct" });
    input.addEventListener("input", () => {
      this._touched.set(input, Date.now());
      pct.textContent = `${input.value} %`;
    });
    input.addEventListener("change", () => {
      this._touched.set(input, Date.now());
      send(Number(input.value) / 100);
    });
    return { input, pct };
  }

  // Nach einer Bewegung kurz nicht ueberschreiben, sonst springt der Regler zurueck
  _setSlider(slider, level) {
    if (Date.now() - (this._touched.get(slider.input) || 0) < 4000) return;
    const value = Math.round((level || 0) * 100);
    slider.input.value = value;
    slider.pct.textContent = `${value} %`;
  }

  _build() {
    const key = (name, label, action, cls = "") => {
      const button = el("button", { className: cls, title: label, onclick: action }, icon(name));
      button.setAttribute("aria-label", label);
      return button;
    };
    const ui = (this._ui = {});
    ui.cover = el("div", { className: "cover" });
    ui.title = el("div", { className: "title" });
    ui.artist = el("div", { className: "sub" });
    ui.list = el("div", { className: "sub" });
    ui.message = el("p", { className: "hint", hidden: true });
    ui.play = key("mdi:play", "Wiedergabe", () =>
      this._player(this._hass.states[this._config.player]?.state === "playing" ? "media_pause" : "media_play"), "main");
    ui.shuffle = key("mdi:shuffle", "Zufall", () =>
      this._player("shuffle_set", { shuffle: !this._hass.states[this._config.player]?.attributes.shuffle }));
    ui.mute = key("mdi:volume-high", "Stumm", () =>
      this._player("volume_mute", { is_volume_muted: !this._hass.states[this._config.player]?.attributes.is_volume_muted }));
    ui.volume = this._slider("Lautst\u00e4rke gesamt", (v) => this._player("volume_set", { volume_level: v }));
    ui.search = el("input", { type: "search", placeholder: "Playlist suchen" });
    ui.search.addEventListener("input", () => { this._filter = ui.search.value.toLowerCase(); this._lists(); });
    ui.sorts = Object.keys(SORT_TEXT).map((sort) => el("button", { textContent: SORT_TEXT[sort], onclick: () => {
      this._sort = sort;
      localStorage.setItem("itunes-fernbedienung-sort", sort);
      this._lists();
    } }));
    ui.back = el("button", { className: "back", onclick: () => { this._folder = this._folder.split("\t").slice(0, -1).join("\t"); this._lists(); } });
    ui.lists = el("div", { className: "lists" });
    ui.listHint = el("p", { className: "hint" });
    ui.zones = el("div");
    ui.zoneHint = el("p", { className: "hint", textContent: "Keine Lautsprecher gefunden. Ist der Windows-Dienst mit iTunes gekoppelt?" });

    ui.sleepText = el("p", { className: "hint" });
    ui.sleepStop = el("button", { textContent: "Abbrechen", onclick: () => this._call("script", "itunes_sleep_abbrechen", {}) });
    ui.sleepKeys = SLEEP_MINUTES.map((minutes) => el("button", { textContent: `${minutes} min`, onclick: () =>
      this._call("script", "itunes_sleep_starten", { minuten: minutes }) }));
    ui.sleep = el("section", {}, el("h3", { textContent: "Sleep" }),
      el("div", { className: "chips" }, ...ui.sleepKeys, ui.sleepStop), ui.sleepText);

    ui.timers = el("div");
    ui.edit = el("div", { className: "edit", hidden: true });
    ui.newTimer = el("button", { className: "add", textContent: "Neuer Timer", onclick: () => this._newTimer() });
    ui.timerBox = el("section", {}, el("h3", { textContent: "Timer" }), ui.timers, ui.edit, ui.newTimer);

    const root = this.shadowRoot || this.attachShadow({ mode: "open" });
    root.replaceChildren(el("style", { textContent: CSS }), el("ha-card", {},
      el("div", { className: "now" }, ui.cover, el("div", { className: "text" }, ui.title, ui.artist, ui.list)),
      el("div", {},
        el("div", { className: "keys" }, ui.shuffle,
          key("mdi:skip-previous", "Zur\u00fcck", () => this._player("media_previous_track")), ui.play,
          key("mdi:skip-next", "Weiter", () => this._player("media_next_track")), ui.mute),
        el("div", { className: "row" }, ui.volume.input, ui.volume.pct), ui.message),
      el("section", {}, el("h3", { textContent: "Lautsprecher" }), ui.zones, ui.zoneHint),
      el("section", {}, el("h3", { textContent: "Playlists" }), ui.search,
        el("div", { className: "seg" }, ...ui.sorts), ui.back, ui.lists, ui.listHint),
      ui.sleep, ui.timerBox));
    this._timerKey = null;
    this._listKey = null;
  }

  _update() {
    const ui = this._ui;
    const state = this._hass.states[this._config.player];
    const attr = state?.attributes || {};
    const offline = !state || ["offline", "error", "unavailable", "unknown"].includes(state.state);
    ui.title.textContent = offline
      ? (state?.state === "error" ? "iTunes ist besch\u00e4ftigt" : "iTunes nicht erreichbar")
      : attr.media_title || "Nichts ausgew\u00e4hlt";
    ui.artist.textContent = offline ? "L\u00e4uft Windows, und ist dort ein Fenster offen?"
      : [attr.media_artist, attr.media_album_name].filter(Boolean).join(" \u00b7 ");
    ui.list.textContent = offline ? "" : attr.media_playlist || "";
    const picture = (!offline && attr.media_title && attr.entity_picture) || "";
    if (picture !== this._picture) {
      this._picture = picture;
      ui.cover.style.backgroundImage = picture ? `url("${picture}")` : "";
      ui.cover.replaceChildren(...(picture ? [] : [icon("mdi:music")]));
    }
    ui.play.firstChild.setAttribute("icon", state?.state === "playing" ? "mdi:pause" : "mdi:play");
    ui.shuffle.classList.toggle("on", !!attr.shuffle);
    ui.mute.firstChild.setAttribute("icon", attr.is_volume_muted ? "mdi:volume-off" : "mdi:volume-high");
    this._setSlider(ui.volume, attr.volume_level);
    this._lists();
    this._speakers();
    this._sleep();
    this._timers();
  }

  // Alle Playlists als { id, title, name, folder }; name ist eindeutig und kommt auch als media_playlist
  _all() {
    const folders = this._hass.states[this._config.playlists]?.attributes.folders || {};
    return Object.entries(folders).flatMap(([folder, rows]) =>
      rows.map(([id, title, name]) => ({ id, title, name: name || title, folder })));
  }

  // Paare (pc)/(ts) desselben Ordners zu einem Eintrag zusammenfassen
  _grouped(all) {
    const groups = new Map();
    for (const p of all) {
      const sort = SORT.exec(p.title)?.[1].toLowerCase();
      const label = sort ? p.title.replace(SORT, "") : p.title;
      const key = JSON.stringify([p.folder, sort ? label : p.id]);
      if (!groups.has(key)) groups.set(key, { label, folder: p.folder, variants: {} });
      const group = groups.get(key);
      if (sort && !group.variants[sort]) group.variants[sort] = p;
      else groups.set(`${key}${p.id}`, { label: p.title, folder: p.folder, variants: { only: p } });
    }
    return [...groups.values()].filter((g) => Object.keys(g.variants).length).map((g) => {
      const { pc, ts, only } = g.variants;
      if (pc && ts) return { ...g, play: g.variants[this._sort], paired: true };
      const single = only || pc || ts;
      return { ...g, label: single.title, play: single };
    }).sort((a, b) => byName(plain(a.label), plain(b.label)));
  }

  _lists() {
    const ui = this._ui;
    const all = this._all();
    const current = this._hass.states[this._config.player]?.attributes.media_playlist || "";
    const listKey = JSON.stringify([all, current, this._filter, this._folder, this._sort]);
    if (listKey === this._listKey) return;
    this._listKey = listKey;

    const show = (text) => (this._config.originalnamen ? { text, stars: "" } : tidy(text));
    const pathText = (path) => path.split("\t").filter(Boolean).map((part) => show(part).text).join(" \u203a ");
    const groups = this._grouped(all);
    const inside = (g, path) => g.folder === path || g.folder.startsWith(`${path}\t`);
    if (this._folder && !groups.some((g) => inside(g, this._folder))) this._folder = "";
    const here = this._folder;
    const playing = (g) => Object.values(g.variants).some((p) => p.name === current);
    const row = (text, note, active, onclick) => el("button", { className: active ? "active" : "", onclick },
      el("span", { textContent: text }), el("span", { textContent: note, title: note }));
    const playRow = (g, text, note) => row(text, note, playing(g), () =>
      this._player("play_media", { media_content_type: "playlist", media_content_id: g.play.id }));
    const listRow = (g, where) => {
      const { text, stars } = show(g.label);
      return playRow(g, text, [stars, where].filter(Boolean).join(" \u00b7 "));
    };

    const rows = [];
    if (this._filter) {
      const words = this._filter.split(/\s+/).filter(Boolean);
      rows.push(...groups.filter((g) => {
        const text = `${g.folder} ${g.label}`.toLowerCase();
        return words.every((word) => text.includes(word));
      }).map((g) => listRow(g, pathText(g.folder))));
    } else {
      const start = here ? `${here}\t` : "";
      const folders = [...new Set(groups.filter((g) => g.folder && g.folder.startsWith(start))
        .map((g) => g.folder.slice(start.length).split("\t")[0]).filter(Boolean))].sort(byName);
      // Playlists mit Unterlisten erscheinen als Ordner, darin ganz oben sie selbst
      const parent = here.split("\t").slice(0, -1).join("\t");
      const self = here && groups.find((g) => g.folder === parent && g.label === here.split("\t").pop());
      if (self) rows.push(playRow(self, `Alles aus ${show(self.label).text}`, ""));
      rows.push(...folders.map((name) => {
        const path = start + name;
        const members = groups.filter((g) => inside(g, path));
        return row(show(name).text, `${members.length} \u203a`, members.some(playing),
          () => { this._folder = path; ui.lists.scrollTop = 0; this._lists(); });
      }));
      rows.push(...groups.filter((g) => g.folder === here && !folders.includes(g.label)).map((g) => listRow(g, "")));
    }
    ui.lists.replaceChildren(...rows);

    ui.back.hidden = !here || !!this._filter;
    ui.back.textContent = `\u2039 ${pathText(here)}`;
    ui.sorts[0].parentElement.hidden = !groups.some((g) => g.paired);
    ui.sorts.forEach((button, i) => {
      const active = Object.keys(SORT_TEXT)[i] === this._sort;
      button.classList.toggle("active", active);
      button.setAttribute("aria-pressed", active);
    });
    ui.listHint.textContent = !all.length ? "Noch keine Playlists geladen. iTunes muss einmal laufen."
      : rows.length ? "" : "Keine passende Playlist.";
  }

  _outputs() {
    const find = (kind) => Object.values(this._hass.states)
      .map((s) => ({ id: s.entity_id, state: s, name: SPEAKERS[kind].exec(s.attributes.friendly_name || "")?.[1] }))
      .filter((z) => z.name && z.id.startsWith("media_player.") && z.state.state !== "unavailable")
      .sort((a, b) => a.name.localeCompare(b.name));
    if (SPEAKERS[this._config.lautsprecher]) return find(this._config.lautsprecher);
    const direct = find("itunes");
    return direct.length ? direct : find("owntone");
  }

  _speakers() {
    const outputs = this._outputs();
    const ids = new Set(outputs.map((z) => z.id));
    for (const [id, zone] of this._zones) if (!ids.has(id)) { zone.row.remove(); this._zones.delete(id); }
    for (const z of outputs) {
      let zone = this._zones.get(z.id);
      if (!zone) {
        const button = el("button", { textContent: z.name, title: z.name, onclick: () =>
          this._call("media_player", this._hass.states[z.id].state === "on" ? "turn_off" : "turn_on", { entity_id: z.id }) });
        const slider = this._slider(`Lautst\u00e4rke ${z.name}`, (v) =>
          this._call("media_player", "volume_set", { entity_id: z.id, volume_level: v }));
        zone = { button, slider, row: el("div", { className: "row zone" }, button, slider.input, slider.pct) };
        this._zones.set(z.id, zone);
        this._ui.zones.append(zone.row);
      }
      const on = z.state.state === "on";
      zone.button.classList.toggle("active", on);
      zone.button.setAttribute("aria-pressed", on);
      // Ausgeschaltete Lautsprecher melden Home Assistant keine Lautstaerke
      zone.slider.input.disabled = !on;
      this._setSlider(zone.slider, z.state.attributes.volume_level);
      if (!on) zone.slider.pct.textContent = "aus";
    }
    this._ui.zoneHint.hidden = outputs.length > 0;
  }

  _sleep() {
    const ui = this._ui;
    const timer = this._hass.states[SLEEP];
    ui.sleep.hidden = !timer;
    clearInterval(this._tick);
    if (!timer) return;
    const fading = this._hass.states[FADE]?.state === "on";
    const running = timer.state === "active";
    ui.sleepStop.hidden = !running && !fading;
    const show = () => {
      const left = Math.max(0, Date.parse(timer.attributes.finishes_at) - Date.now()) / 1000;
      ui.sleepText.textContent = fading ? "Musik wird leiser und h\u00e4lt gleich an."
        : running ? `Musik blendet aus in ${Math.floor(left / 60)}:${String(Math.floor(left % 60)).padStart(2, "0")} min`
        : "Blendet die Musik nach dieser Zeit aus und h\u00e4lt sie an.";
    };
    show();
    if (running && !fading && this.isConnected) this._tick = setInterval(show, 1000);
  }

  connectedCallback() {
    if (!this.floating) {
      VISIBLE.add(this);
      // Der schwebende Knopf benutzt dieselben Einstellungen
      localStorage.setItem(FLOAT_CONFIG, JSON.stringify(this._config || {}));
    }
    if (this._hass && this._ui) this._update();
  }

  disconnectedCallback() {
    VISIBLE.delete(this);
    clearInterval(this._tick);
  }

  _timerList() {
    const list = this._hass.states[TIMERS]?.attributes.timers;
    return Array.isArray(list) ? list : [];
  }

  _saveTimers(list) {
    const sorted = [...list].sort((a, b) => a.zeit.localeCompare(b.zeit));
    return this._call("script", "itunes_timer_speichern", { timers: sorted });
  }

  _dayText(days) {
    const key = [...days].sort().join("");
    if (!key) return "Einmal";
    return { "0123456": "Jeden Tag", "01234": "Mo bis Fr", "56": "Wochenende" }[key]
      || [...days].sort().map((day) => DAYS[day]).join(", ");
  }

  _timers() {
    const ui = this._ui;
    ui.timerBox.hidden = !this._hass.states[TIMERS];
    const list = this._timerList();
    const outputs = this._outputs();
    const key = JSON.stringify([list, outputs.map((z) => [z.id, z.name])]);
    if (key === this._timerKey) return;
    this._timerKey = key;
    ui.timers.replaceChildren(...list.map((t) => {
      const names = t.lautsprecher.map((id) => outputs.find((z) => z.id === id)?.name || id.replace(/^media_player\.(owntone_output_)?|_airtunes_speaker$/g, ""));
      const info = [this._dayText(t.tage), t.playlist ? tidy(t.titel).text : "Weiterspielen",
        names.join(", ") || "Lautsprecher wie zuletzt", `${t.lautstaerke} %`, durationText(t.dauer ?? 60)].join(" \u00b7 ");
      const open = el("button", { className: "open", title: info, onclick: () => this._edit({ ...t }) },
        el("strong", { textContent: t.zeit }), el("span", { textContent: info }));
      const toggle = el("button", { className: "switch", textContent: t.aktiv ? "Ein" : "Aus", onclick: () =>
        this._saveTimers(this._timerList().map((x) => (x.id === t.id ? { ...x, aktiv: !x.aktiv } : x))) });
      toggle.setAttribute("aria-label", `Timer ${t.zeit}`);
      toggle.setAttribute("aria-pressed", t.aktiv);
      toggle.classList.toggle("primary", t.aktiv);
      return el("div", { className: `timer${t.aktiv ? "" : " off"}` }, open, toggle);
    }));
  }

  // Neuer Timer beginnt mit dem, was gerade eingestellt ist
  _newTimer() {
    const attr = this._hass.states[this._config.player]?.attributes || {};
    const now = this._all().find((p) => p.name === attr.media_playlist);
    this._edit({
      id: `t${Date.now()}`, zeit: "07:00", tage: [0, 1, 2, 3, 4], playlist: now?.id || "", titel: now?.title || "",
      lautsprecher: this._outputs().filter((z) => z.state.state === "on").map((z) => z.id),
      lautstaerke: Math.max(1, Math.round((attr.volume_level || 0.3) * 100)), dauer: 60, aktiv: true,
    });
  }

  _edit(draft) {
    const box = this._ui.edit;
    const known = this._timerList().some((t) => t.id === draft.id);
    const chip = (text, list, value) => {
      const paint = () => {
        button.classList.toggle("active", list.includes(value));
        button.setAttribute("aria-pressed", list.includes(value));
      };
      const button = el("button", { textContent: text, onclick: () => {
        const at = list.indexOf(value);
        if (at < 0) list.push(value); else list.splice(at, 1);
        paint();
      } });
      paint();
      return button;
    };
    draft.tage = [...draft.tage];
    draft.lautsprecher = [...draft.lautsprecher];

    const time = el("input", { type: "time", value: draft.zeit });
    const select = el("select", {}, el("option", { value: "", textContent: "Weiterspielen, wo iTunes steht" }));
    const all = this._all();
    for (const folder of [...new Set(all.map((p) => p.folder))].sort(byName)) {
      const group = el("optgroup", { label: folder.split("\t").map((part) => tidy(part).text).join(" \u203a ") || "Ohne Ordner" });
      group.append(...all.filter((p) => p.folder === folder).sort((a, b) => byName(plain(a.title), plain(b.title)))
        .map((p) => el("option", { value: p.id, textContent: p.title })));
      select.append(group);
    }
    if (draft.playlist && !all.some((p) => p.id === draft.playlist)) {
      select.append(el("option", { value: draft.playlist, textContent: `${draft.titel} (nicht gefunden)` }));
    }
    select.value = draft.playlist;
    const outputs = this._outputs().map((z) => ({ id: z.id, name: z.name }));
    for (const id of draft.lautsprecher) if (!outputs.some((z) => z.id === id)) outputs.push({ id, name: id });
    const volume = this._slider("Lautst\u00e4rke des Timers", () => {});
    volume.input.min = 1;
    volume.input.value = draft.lautstaerke;
    volume.pct.textContent = `${draft.lautstaerke} %`;

    const duration = el("select", {}, ...TIMER_MINUTES.map((m) => el("option", { value: m, textContent: durationText(m) })));
    duration.value = draft.dauer ?? 60;

    const close = () => { box.hidden = true; this._ui.newTimer.hidden = false; };
    const save = () => {
      if (!time.value) { time.focus(); return; }
      const timer = { ...draft, zeit: time.value.slice(0, 5), tage: draft.tage.sort(), playlist: select.value,
        titel: all.find((p) => p.id === select.value)?.title || (select.value ? draft.titel : ""),
        lautstaerke: Number(volume.input.value), dauer: Number(duration.value), aktiv: true };
      this._saveTimers([...this._timerList().filter((t) => t.id !== draft.id), timer]);
      close();
    };
    const remove = () => { this._saveTimers(this._timerList().filter((t) => t.id !== draft.id)); close(); };
    box.replaceChildren(
      el("label", {}, "Uhrzeit", time),
      el("div", {}, "Tage (keiner = einmal)", el("div", { className: "chips" }, ...DAYS.map((day, i) => chip(day, draft.tage, i)))),
      el("label", {}, "Playlist", select),
      el("div", {}, "Lautsprecher (keiner = wie zuletzt)", el("div", { className: "chips" }, ...outputs.map((z) => chip(z.name, draft.lautsprecher, z.id)))),
      el("div", {}, "Lautst\u00e4rke", el("div", { className: "row" }, volume.input, volume.pct)),
      el("label", {}, "Spieldauer, danach ausblenden", duration),
      el("div", { className: "chips" }, el("button", { className: "primary", textContent: "Speichern", onclick: save }),
        el("button", { textContent: "Abbrechen", onclick: close }),
        ...(known ? [el("button", { className: "danger", textContent: "L\u00f6schen", onclick: remove })] : [])));
    box.hidden = false;
    this._ui.newTimer.hidden = true;
  }
}

if (!customElements.get("itunes-fernbedienung")) customElements.define("itunes-fernbedienung", ItunesFernbedienung);

// Schwebender Knopf auf jeder Seite, solange Musik laeuft. Abschalten: knopf: false in der Karte.
class ItunesFernbedienungKnopf extends HTMLElement {
  connectedCallback() {
    if (this.shadowRoot) return;
    this._open = el("button", { className: "open", title: "Musik steuern", hidden: true, onclick: () => this._show() }, icon("mdi:music"));
    this._open.setAttribute("aria-label", "Musik steuern");
    const close = el("button", { title: "Schlie\u00dfen", onclick: () => this._dialog.close() }, icon("mdi:close"));
    close.setAttribute("aria-label", "Schlie\u00dfen");
    this._body = el("div");
    this._dialog = el("dialog", {}, el("div", { className: "bar" }, "Musik", close), this._body);
    this._dialog.setAttribute("aria-label", "Musik steuern");
    this._dialog.addEventListener("click", (event) => { if (event.target === this._dialog) this._dialog.close(); });
    this._dialog.addEventListener("close", () => { this._card = null; this._body.replaceChildren(); this._check(); });
    this.attachShadow({ mode: "open" }).append(el("style", { textContent: FLOAT_CSS }), this._open, this._dialog);
    setInterval(() => this._check(), 1000);
    this._check();
  }

  _settings() {
    try { return JSON.parse(localStorage.getItem(FLOAT_CONFIG)) || {}; } catch { return {}; }
  }

  _check() {
    const hass = document.querySelector("home-assistant")?.hass;
    if (!hass?.states) return;
    if (this._card && this._card._hass !== hass) this._card.hass = hass;
    const config = this._settings();
    if (hass.states[config.player || "media_player.itunes"]?.state === "playing") this._playedAt = Date.now();
    // Nach einer Pause noch kurz stehen lassen, damit man weiterspielen kann
    const recent = Date.now() - (this._playedAt || 0) < FLOAT_AFTER_PAUSE;
    this._open.hidden = config.knopf === false || !recent || VISIBLE.size > 0 || this._dialog.open;
  }

  _show() {
    const hass = document.querySelector("home-assistant")?.hass;
    if (!hass) return;
    const card = document.createElement("itunes-fernbedienung");
    card.floating = true;
    card.setConfig(this._settings());
    card.hass = hass;
    this._card = card;
    this._body.replaceChildren(card);
    this._dialog.showModal();
    this._check();
  }
}
if (!customElements.get("itunes-fernbedienung-knopf")) {
  customElements.define("itunes-fernbedienung-knopf", ItunesFernbedienungKnopf);
  document.body.append(document.createElement("itunes-fernbedienung-knopf"));
}

window.customCards = window.customCards || [];
window.customCards.push({ type: "itunes-fernbedienung", name: "iTunes-Fernbedienung", description: `Playlists, Lautsprecher und Lautstaerke (${VERSION})` });
