"use strict";

/* ---------- The curves and the times of the presentation video (theme.ts, Wordmark.tsx and Ends.tsx) ---------- */

const FPS = 30;
const BEAT = 60 / 121.03;
const LETTER = { every: 55, length: 620, secondStroke: 110, dotAt: 350, dotLength: 200 };
const SYMBOL_START = 800;
const WRITE_DELAY = (4 / FPS) * 1000;
const MOVE_START = (Math.round(4 * BEAT * FPS) / FPS) * 1000;
const NAME_MOVES = (20 / FPS) * 1000;
const WINDOW_RISES = (30 / FPS) * 1000;
const CAMERA_FROM = 1540 / 1660;
const OPENING_ENDS = MOVE_START + WINDOW_RISES;
/** Where the name is written: its centre and its width, as parts of the window. */
const WRITTEN = { wide: { y: 540 / 1080, width: 1480 / 1920 }, tall: { y: 900 / 1920, width: 1000 / 1080 } };
/** The size of the drawing of the name, in its own units. */
const NAME_SIZE = { width: 218.5, height: 30.5 };
const NAME_RATIO = NAME_SIZE.height / NAME_SIZE.width;
const MOST_GROWTH = 1.12;

/** The same curve as `cubic-bezier` in CSS. */
const bezier = (x1, y1, x2, y2) => {
  const at = (a, b, t) => 3 * a * t * (1 - t) ** 2 + 3 * b * t * t * (1 - t) + t ** 3;
  return (x) => {
    if (x <= 0 || x >= 1) return Math.min(Math.max(x, 0), 1);
    let low = 0, high = 1;
    for (let step = 0; step < 24; step++) {
      const middle = (low + high) / 2;
      if (at(x1, x2, middle) < x) low = middle; else high = middle;
    }
    return at(y1, y2, (low + high) / 2);
  };
};
const ENTER = bezier(0.23, 1, 0.32, 1);
const DRAW = bezier(0.77, 0, 0.175, 1);
/** What moves is left to the browser, which does it apart from the scroll and from this code. */
const SETTLE = "cubic-bezier(0.2, 0, 0, 1)";
const GLIDE = "cubic-bezier(0.45, 0, 0.15, 1)";
/** The name leaves for the bar after these pixels of scroll, in this time. */
const LEAVE = 12;
const FLIGHT = 520;

const progress = (now, start, end, curve) => curve((now - start) / (end - start));
const mix = (a, b, t) => a + (b - a) * t;
const $ = (id) => document.getElementById(id);
const root = document.documentElement;
const lessMotion = matchMedia("(prefers-reduced-motion: reduce)");

/* ---------- The name: written, moved to its place and, with the scroll, to the bar ---------- */

const name = $("name"), slot = $("name-slot"), dock = $("dock"), appWindow = $("window"), bar = document.querySelector(".bar");

/** Each stroke of the name with the time at which it starts and ends. */
const strokes = [];
name.querySelectorAll("[data-letter]").forEach((letter, index) => {
  letter.querySelectorAll("path").forEach((path, order) => {
    const start = index * LETTER.every;
    if (path.dataset.fragment) strokes.push({ path, start: start + LETTER.dotAt, end: start + LETTER.dotAt + LETTER.dotLength });
    else strokes.push({ path, start: start + order * LETTER.secondStroke, end: start + order * LETTER.secondStroke + LETTER.length });
  });
});
name.querySelectorAll("[data-draw]").forEach((path) => {
  const [start, end] = path.dataset.draw.split(" ").map(Number);
  strokes.push({ path, start: SYMBOL_START + start, end: SYMBOL_START + end });
});

// The dashes are measured as parts of each stroke.
for (const { path } of strokes) if (!path.dataset.fragment) path.setAttribute("pathLength", 1);

const write = (ms) => {
  for (const { path, start, end } of strokes) {
    if (path.dataset.fragment) {
      const [from, to] = path.dataset.fragment.split(" ").map(Number), centre = (from + to) / 2;
      const shown = progress(ms, start, end, ENTER);
      path.style.opacity = shown * Number(path.getAttribute("opacity") ?? 1);
      path.setAttribute("transform", `translate(${centre} ${centre}) scale(${0.4 + 0.6 * shown}) translate(${-centre} ${-centre})`);
    } else {
      // Before a stroke starts not even its round end shows.
      const shown = progress(ms, start, end, DRAW);
      path.style.display = shown > 0 ? "" : "none";
      if (shown < 1) path.setAttribute("stroke-dasharray", `${shown} 2`); else path.removeAttribute("stroke-dasharray");
    }
  }
};

/** The width nearest to the one of the design with which each unit of the name takes whole pixels, on any screen and with any zoom. */
const fitWidth = (width) => {
  const pixels = (width / NAME_SIZE.width) * devicePixelRatio;
  const whole = Math.round(pixels) > pixels * MOST_GROWTH ? Math.floor(pixels) : Math.round(pixels);
  return whole > 0 ? (whole / devicePixelRatio) * NAME_SIZE.width : width;
};
const fit = (element, property) => {
  root.style.removeProperty(property);
  root.style.setProperty(property, `${fitWidth(element.getBoundingClientRect().width)}px`);
};

const places = {};
const measure = () => {
  fit(slot, "--name-fit");
  fit(dock, "--dock-fit");
  const box = (element, scroll) => {
    const { left, top, width, height } = element.getBoundingClientRect();
    return { x: left + width / 2, y: top + height / 2 + scroll, width };
  };
  const { clientWidth: width, clientHeight: height } = root;
  const written = width / height < 0.9 ? WRITTEN.tall : WRITTEN.wide;
  places.placed = box(slot, scrollY);
  places.dock = box(dock, 0);
  // In a very wide window the name keeps the size that it has in the video.
  places.written = { x: width / 2, y: written.y * height, width: Math.min(written.width * width, (height * 1480) / 1080, width - 32) };
};

/** At rest it falls on whole pixels of the screen. */
const snap = (value) => Math.round(value * devicePixelRatio) / devicePixelRatio;

const frameAt = ({ x, y, width }, drawn) => `translate(${x - width / 2}px, ${y - (width * NAME_RATIO) / 2}px) scale(${width / drawn})`;

/** The name stays in a place, drawn at its real size. */
const rest = ({ x, y, width }) => {
  name.style.width = `${width}px`;
  name.style.transform = `translate(${snap(x - width / 2)}px, ${snap(y - (width * NAME_RATIO) / 2)}px)`;
};

let docked = false, flight = null;
const home = () => (docked ? places.dock : places.placed);

/** The name goes from one place to another. It is drawn once, at the larger size, so that nothing is enlarged on the way. */
const fly = (from, to, duration, easing) => {
  flight?.cancel();
  const drawn = Math.max(from.width, to.width);
  name.style.width = `${drawn}px`;
  name.style.transform = "none";
  const current = name.animate({ transform: [frameAt(from, drawn), frameAt(to, drawn)] }, { duration, easing, fill: "both" });
  flight = current;
  current.onfinish = () => {
    if (flight !== current) return;
    rest(home());
    flight = null;
    current.cancel();
  };
};

/** Where the name is now, also in the middle of a flight. */
const whereabouts = () => {
  const { left, top, width, height } = name.getBoundingClientRect();
  return { x: left + width / 2, y: top + height / 2, width };
};

const follow = () => {
  const next = scrollY > LEAVE;
  if (next === docked) return;
  docked = next;
  bar.classList.toggle("docked", docked);
  if (lessMotion.matches) rest(home()); else fly(whereabouts(), home(), FLIGHT, SETTLE);
};

/** The name goes at once to where it belongs, without a flight. */
const settle = () => {
  flight?.cancel();
  flight = null;
  docked = scrollY > LEAVE;
  bar.classList.toggle("docked", docked);
  rest(home());
};

const showCaption = (caption) => caption.classList.add("shown");
let opening = root.classList.contains("opening"), opened = 0, moving = false;

const reveal = () => {
  root.classList.remove("opening");
  root.classList.add("opened");
  showCaption($("hero-title"));
};

const finishOpening = () => {
  if (!opening) return;
  opening = false;
  const from = whereabouts();
  reveal();
  write(Infinity);
  name.style.visibility = "";
  appWindow.getAnimations().forEach((animation) => animation.finish());
  docked = scrollY > LEAVE;
  bar.classList.toggle("docked", docked);
  // Who scrolls before the end sees the name go from where it is.
  if (Math.abs(from.width - home().width) > 1) fly(from, home(), FLIGHT, SETTLE); else settle();
};

const openingFrame = (now) => {
  if (!opening) return;
  if (!opened) {
    opened = now;
    name.style.visibility = "visible";
    const rise = { duration: WINDOW_RISES, delay: MOVE_START, fill: "backwards" };
    appWindow.animate({ translate: [`0 ${innerHeight + 60}px`, "0 0"] }, { ...rise, easing: SETTLE });
    appWindow.animate({ scale: [CAMERA_FROM, 1] }, { ...rise, easing: GLIDE });
  }
  const ms = now - opened;
  if (ms < MOVE_START) write(ms - WRITE_DELAY);
  else if (!moving) {
    moving = true;
    write(Infinity);
    fly(places.written, places.placed, NAME_MOVES, GLIDE);
  }
  if (ms >= MOVE_START + NAME_MOVES * 0.6 && root.classList.contains("opening")) reveal();
  if (ms >= OPENING_ENDS) finishOpening(); else requestAnimationFrame(openingFrame);
};

measure();
if (opening) {
  write(-1);
  rest(places.written);
  for (const event of ["wheel", "touchmove", "keydown", "pointerdown"]) addEventListener(event, finishOpening, { once: true, passive: true });
  requestAnimationFrame(openingFrame);
} else {
  showCaption($("hero-title"));
  settle();
}
// The work of the scroll is done once a frame, and only for what is seen.
let queued = false, reading = false;
addEventListener("scroll", () => {
  if (queued) return;
  queued = true;
  requestAnimationFrame(() => {
    queued = false;
    if (!opening) follow(); else if (scrollY > 4) finishOpening();
    if (reading) read();
  });
}, { passive: true });
const adapt = () => {
  measure();
  // A flight that is under way ends in the new place by itself.
  if (opening && !moving) rest(places.written); else if (!opening && !flight) settle();
};
new ResizeObserver(adapt).observe(root);
/** A window that goes to another screen keeps its size, but not the number of its pixels. */
const watchScreen = () => matchMedia(`(resolution: ${devicePixelRatio}dppx)`).addEventListener("change", () => { adapt(); watchScreen(); }, { once: true });
watchScreen();

/* ---------- Captions ---------- */

const captions = new IntersectionObserver((entries) => {
  for (const { isIntersecting, target } of entries) if (isIntersecting) { showCaption(target); captions.unobserve(target); }
}, { rootMargin: "0px 0px -12% 0px" });
document.querySelectorAll("h2.caption").forEach((caption) => captions.observe(caption));

/* ---------- Recordings that repeat: loaded when they are near, and playing only while they are seen ---------- */

const phone = matchMedia("(max-width: 700px)");
const stills = lessMotion.matches || navigator.connection?.saveData === true;
const NEAR = "700px 0px";
/** The end of each recording fades into its beginning, in seconds. */
const FADE = 0.4;
/** The seconds of the dictation in which the keys are held. */
const HELD = { from: 0.49, to: 3.73 };
const loops = new Map();

class Loop {
  constructor(host) {
    this.host = host;
    this.eager = "eager" in host.dataset;
    this.videos = new Map();
    this.near = this.seen = false;
    this.image = host.appendChild(new Image());
    this.image.decoding = "async";
    this.show(host.dataset.clip);
    phone.addEventListener("change", () => {
      this.videos.forEach((video) => this.drop(video));
      this.videos.clear();
      this.show(this.clip);
    });
    new IntersectionObserver(([entry]) => { this.near = entry.isIntersecting; this.sync(); }, { rootMargin: NEAR }).observe(host);
    new IntersectionObserver(([entry]) => { this.seen = entry.isIntersecting; this.sync(); }, { threshold: 0.05 }).observe(host);
  }

  named(clip) { return `${clip}-${phone.matches ? "tall" : "wide"}`; }

  /** Another recording. What is on the screen stays there until the new one moves, so nothing flashes. */
  show(clip) {
    this.clip = clip;
    this.sync();
  }

  label() { this.image.alt = text(`clip.${this.clip}`); }

  video(file) {
    if (this.videos.has(file)) return this.videos.get(file);
    const video = document.createElement("video");
    video.muted = video.loop = video.playsInline = video.disableRemotePlayback = true;
    video.tabIndex = -1;
    video.setAttribute("aria-hidden", "true");
    video.preload = "auto";
    video.src = `assets/video/${file}.mp4`;
    video.addEventListener("playing", () => { if (file === this.named(this.clip)) this.reveal(video); });
    this.videos.set(file, video);
    this.host.append(video);
    return video;
  }

  reveal(video) {
    this.videos.forEach((other) => {
      other.classList.toggle("on", other === video);
      if (other !== video) other.pause();
    });
    clearTimeout(this.timer);
    if (this.onEnd) this.timer = setTimeout(() => { if (!video.paused) this.onEnd?.(); }, (video.duration - FADE - video.currentTime) * 1000);
    this.onReveal?.(video);
  }

  /** Lets the browser free the memory of a video. */
  drop(video) {
    video.pause();
    video.removeAttribute("src");
    video.load();
    video.remove();
  }

  sync() {
    if (!this.near && !this.eager) return;
    const file = this.named(this.clip), source = `assets/img/${file}${stills ? "-still" : ""}.webp`;
    // Behind a video that is shown, the image only changes for who hears the page.
    if (!this.image.src.endsWith(source)) this.image.src = source;
    this.label();
    if (stills) return;
    const video = this.video(file);
    if (this.seen && !document.hidden) {
      if (video.paused && !video.classList.contains("on")) video.currentTime = 0;
      video.play().catch(() => {});
    } else {
      this.videos.forEach((other) => other.pause());
    }
  }

  /** The next recording of a list, so that the change does not wait for the network. */
  prepare(clip) { if (!stills && this.near) this.video(this.named(clip)); }
}

document.querySelectorAll(".loop").forEach((host) => loops.set(host.id, new Loop(host)));
const syncAll = () => loops.forEach((loop) => loop.sync());
document.addEventListener("visibilitychange", syncAll);
// A phone that saves battery does not start a video by itself: the first touch does it.
addEventListener("pointerdown", syncAll, { once: true, passive: true });

const keys = $("keys"), dictation = loops.get("dictation-loop");
dictation.onReveal = (video) => {
  if (dictation.watching) return;
  dictation.watching = true;
  const look = () => {
    keys.classList.toggle("held", !video.paused && video.currentTime >= HELD.from && video.currentTime < HELD.to);
    if (video.paused) dictation.watching = false; else requestAnimationFrame(look);
  };
  look();
};

/* ---------- Tabs, with the arrows of the keyboard ---------- */

document.querySelectorAll("[data-tabs]").forEach((list) => {
  const tabs = [...list.querySelectorAll("[role=tab]")], loop = loops.get(list.dataset.tabs);
  const next = (step) => tabs[(tabs.findIndex((tab) => tab.tabIndex === 0) + step + tabs.length) % tabs.length];
  const select = (tab, focus) => {
    for (const other of tabs) { other.setAttribute("aria-selected", other === tab); other.tabIndex = other === tab ? 0 : -1; }
    if (focus) tab.focus({ preventScroll: true });
    if (list.scrollWidth > list.clientWidth) list.scrollTo({ left: tab.offsetLeft - 16, behavior: lessMotion.matches ? "auto" : "smooth" });
    if (tab.dataset.text) { $("start-text").dataset.i18n = tab.dataset.text; $("start-text").textContent = text(tab.dataset.text); }
    loop.show(tab.dataset.clip);
    if (loop.onEnd) loop.prepare(next(1).dataset.clip);
  };
  /** Who chooses one wants to see that one: it repeats instead of going on. */
  const choose = (tab, focus) => { loop.onEnd = null; select(tab, focus); };
  list.addEventListener("click", ({ target }) => { const tab = target.closest("[role=tab]"); if (tab) choose(tab); });
  list.addEventListener("pointerover", ({ target }) => { const tab = target.closest("[role=tab]"); if (tab) loop.prepare(tab.dataset.clip); });
  list.addEventListener("keydown", (event) => {
    const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key];
    if (!step) return;
    event.preventDefault();
    choose(next(step), true);
  });
  if ("advance" in list.dataset) loop.onEnd = () => select(next(1));
});

/* ---------- Light or dark ---------- */

const compare = $("compare");
compare.querySelector("input").addEventListener("input", ({ target }) => compare.style.setProperty("--at", `${100 - target.value}%`));
compare.querySelector("input").style.direction = "rtl";

/* ---------- Privacy: the word that is read, with the scroll ---------- */

const transcript = $("transcript");
const clock = (seconds) => `00:${String(seconds).padStart(2, "0")}`;
let words = [], readTo = null;
const splitWords = () => {
  let second = 0;
  words = [...transcript.children].flatMap((line) => {
    const sentence = text(line.querySelector("[data-i18n]").dataset.i18n);
    line.querySelector("time")?.remove();
    const time = document.createElement("time");
    time.textContent = clock(second);
    time.setAttribute("aria-hidden", "true");
    line.prepend(time);
    const holder = line.querySelector("[data-i18n]");
    holder.replaceChildren(...sentence.split(" ").flatMap((word) => {
      const item = document.createElement("b");
      item.textContent = word;
      return [item, " "];
    }));
    second += Math.round(sentence.split(" ").length / 2.5);
    return [...holder.children];
  });
  readTo = null;
  read();
};
const read = () => {
  const { top, height } = transcript.getBoundingClientRect(), line = innerHeight * 0.62;
  const now = lessMotion.matches ? words.length : Math.floor(((line - top) / height) * words.length);
  if (now === readTo) return;
  readTo = now;
  words.forEach((word, index) => { word.classList.toggle("read", index <= now); word.classList.toggle("now", index === now); });
  for (const item of transcript.children) item.classList.toggle("on", item.querySelector(".now") !== null);
};
new IntersectionObserver(([entry]) => { reading = entry.isIntersecting; read(); }).observe(transcript);

/* ---------- Language: English first, and the one that was chosen after that ---------- */

const translate = (language) => {
  setLanguage(language);
  root.lang = language;
  document.title = text("title");
  document.querySelectorAll("[data-i18n]").forEach((item) => { item.textContent = text(item.dataset.i18n); });
  document.querySelectorAll("[data-i18n-label]").forEach((item) => item.setAttribute("aria-label", text(item.dataset.i18nLabel)));
  document.querySelectorAll("[data-i18n-alt]").forEach((item) => { item.alt = text(item.dataset.i18nAlt); });
  document.querySelectorAll("[data-lang]").forEach((button) => button.setAttribute("aria-pressed", button.dataset.lang === language));
  const labels = [...document.querySelectorAll("thead th")].map((cell) => cell.textContent);
  document.querySelectorAll("tbody tr").forEach((row) => [...row.cells].slice(2).forEach((cell, index) => { cell.dataset.label = labels[index + 2]; }));
  loops.forEach((loop) => loop.label());
  splitWords();
  adapt();
};
document.querySelectorAll("[data-lang]").forEach((button) => button.addEventListener("click", () => {
  translate(button.dataset.lang);
  try { localStorage.setItem("language", button.dataset.lang); } catch { /* The choice lasts until the page is closed. */ }
}));
let saved = null;
try { saved = localStorage.getItem("language"); } catch { /* English, then. */ }
translate(new URLSearchParams(location.search).get("lang") ?? saved ?? "en");

/* ---------- The latest version. Without an answer, the links go to the one that is written in the page. ---------- */

const MEGABYTE = 1e6;
const findLatest = () => fetch("https://api.github.com/repos/alexbernaldo/TranscriptorX/releases/latest")
  .then((answer) => (answer.ok ? answer.json() : Promise.reject(new Error(`GitHub answered ${answer.status}`))))
  .then(({ tag_name: tag, assets }) => {
    const image = assets.find((asset) => asset.name.endsWith(".dmg"));
    if (!image) return;
    document.querySelectorAll("[data-download]").forEach((link) => { link.href = image.browser_download_url; });
    document.querySelector("[data-version]").textContent = tag.replace(/^v/, "");
    document.querySelector("[data-size]").textContent = Math.round(image.size / MEGABYTE);
  })
  .catch(() => {});
(window.requestIdleCallback ?? setTimeout)(findLatest);
