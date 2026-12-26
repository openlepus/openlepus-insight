const byId = (id) => document.getElementById(id);
const svgNS = "http://www.w3.org/2000/svg";
let root;
const stack = [];
const current = () => stack.at(-1);
const dom = {
  begin(id) {
    root = byId(id);
    stack.push(document.createDocumentFragment());
  },
  push(tag) {
    const node =
      tag === "svg" || current().namespaceURI === svgNS
        ? document.createElementNS(svgNS, tag)
        : document.createElement(tag);
    current().append(node);
    stack.push(node);
  },
  attr(name, value) {
    current().setAttribute(name, value);
  },
  text(value) {
    current().append(document.createTextNode(value));
  },
  pop() {
    stack.pop();
  },
  commit() {
    root.replaceChildren(stack.pop());
  },
};
const $ = (id) => document.getElementById(id),
  q = (s) => document.querySelector(s);
const paths = {
  mapicon: "M9 4h6v5H9zM3 16h6v5H3zM15 16h6v5h-6zM12 9v4M6 16v-3h12v3",
  server: "M3 4h18v6H3zM3 14h18v6H3zM6 7h1M6 17h1",
  layers: "M2 7l10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5",
  link: "M10 13a5 5 0 0 0 7 .3l4-4a5 5 0 0 0-7-7l-2 2M14 11a5 5 0 0 0-7-.3l-4 4a5 5 0 0 0 7 7l2-2",
  rank: "M4 20v-8h4v8M10 20V4h4v16M16 20V9h4v11M2 20h20",
  pulse: "M2 12h5l3-9 4 18 3-9h5",
  wave: "M2 17l6-7 5 4 8-10M15 4h6v6",
  transfer: "M3 7h18l-4-4M21 17H3l4 4",
  db: "M3 6a9 3.5 0 1 0 18 0 9 3.5 0 1 0-18 0v12a9 3.5 0 0 0 18 0V6M3 12a9 3.5 0 0 0 18 0",
  pc: "M2 4h20v13H2zM8 21h8M12 17v4",
  drive: "M2 13l4-9h12l4 9v7H2zM2 13h20M6 16h1M10 16h1",
  searchicon: "M18 10a8 8 0 1 0-16 0 8 8 0 1 0 16 0M16 16l6 6",
  play: "M4 5h16v14H4zM10 9l5 3-5 3z",
  down: "M6 9l6 6 6-6",
  up: "M6 15l6-6 6 6",
  left: "M15 6l-6 6 6 6",
  right: "M9 6l6 6-6 6",
  x: "M5 5l14 14M19 5L5 19",
  plus: "M4 12h16M12 4v16",
  minus: "M4 12h16",
  fit: "M3 8V3h5M16 3h5v5M3 16v5h5M16 21h5v-5M8 8h8v8H8z",
  full: "M3 9V3h6M15 3h6v6M21 15v6h-6M9 21H3v-6",
  chart: "M2 16l6-9 7 7 7-10M2 21h20",
  eye: "M2 12q10-16 20 0-10 16-20 0M15 12a3 3 0 1 0-6 0 3 3 0 1 0 6 0",
  hidden: "M3 3l18 18M3 12q9-16 18 0-9 16-18 0",
  pause: "M8 5v14M16 5v14",
  clock: "M21 12a9 9 0 1 0-18 0 9 9 0 1 0 18 0M12 7v5l3 2",
};
function icons() {
  $("symbols").innerHTML = Object.entries(paths)
    .map(
      ([id, d]) =>
        '<symbol id="' +
        id +
        '" viewBox="0 0 24 24"><path d="' +
        d +
        '" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></symbol>',
    )
    .join("");
}
let call,
  drag,
  skip = false,
  zoom = 1,
  dx = 0,
  dy = 0,
  focus,
  positions = new Map(),
  touched = false;
function layout() {
  const g = $("viewport");
  if (!g) return;
  const map = $("map"),
    nodes = [...g.querySelectorAll(".node")],
    points = new Map();
  const mobile = innerWidth <= 760 && nodes.length > 1;
  const W = mobile ? 490 : +map.dataset.w,
    H = mobile
      ? Math.ceil(nodes.length / 2) * map.dataset.pitch
      : +map.dataset.h;
  map.setAttribute("viewBox", "0 0 " + W + " " + H);
  g.setAttribute(
    "transform",
    "translate(" +
      (W / 2 + dx) +
      " " +
      (H / 2 + dy) +
      ") scale(" +
      zoom +
      ") translate(" +
      -W / 2 +
      " " +
      -H / 2 +
      ")",
  );
  nodes.forEach((n, i) => {
    const id = n.dataset.node,
      h = +n.firstElementChild.getAttribute("height");
    const [x, y] =
      positions.get(id) ||
      (mobile
        ? [i % 2 ? 385 : 105, (Math.floor(i / 2) + 0.5) * map.dataset.pitch]
        : [+n.dataset.x, +n.dataset.y]);
    points.set(id, [x, y, h]);
    n.setAttribute(
      "transform",
      "translate(" + (x - 88) + " " + (y - h / 2) + ")",
    );
  });
  g.querySelectorAll(".edge").forEach((n) => {
    const [x, ay, ha] = points.get(n.dataset.a),
      [u, by, hb] = points.get(n.dataset.b);
    const sep = +n.dataset.sep,
      off = (k, h) => (k < 0 ? 0 : 92 + k * 32 - h / 2),
      y = ay + off(+n.dataset.pa, ha),
      v = by + off(+n.dataset.pb, hb);
    const mx = (x + u) / 2,
      my = (y + v) / 2;
    const bend = sep % 2 ? Math.ceil(sep / 2) * 40 : -sep * 20;
    let path =
        "M" +
        x +
        " " +
        y +
        " C" +
        mx +
        " " +
        (y + bend) +
        " " +
        mx +
        " " +
        (v + bend) +
        " " +
        u +
        " " +
        v,
      tx = mx,
      ty = my + bend * 0.75;
    if (x === u) {
      const dir = x > W / 2 ? -1 : 1;
      tx = x + dir * (mobile ? 120 : 150);
      ty = my + bend;
      path =
        "M" +
        x +
        " " +
        y +
        " Q" +
        (2 * tx - x) +
        " " +
        (2 * ty - my) +
        " " +
        x +
        " " +
        v;
      if (ay === by) {
        tx = x;
        ty = ay - ha / 2 - 22;
        path =
          "M" +
          (x - 50) +
          " " +
          ay +
          " Q" +
          x +
          " " +
          (2 * ty - ay) +
          " " +
          (x + 50) +
          " " +
          ay;
      }
    }
    n.querySelectorAll("path").forEach((p) => p.setAttribute("d", path));
    n.querySelector("g").setAttribute(
      "transform",
      "translate(" + tx + " " + ty + ")",
    );
  });
}
function resize(i) {
  if (!i) {
    zoom = 1;
    dx = dy = 0;
    positions.clear();
  } else zoom = Math.max(0.55, Math.min(32, zoom * (i > 0 ? 1.18 : 1 / 1.18)));
  layout();
}
function act(el) {
  const a = el.dataset.action,
    i = Number(el.dataset.i || 0);
  const fromRank = el.closest("#ranking");
  if (fromRank && a === "pick") window.scrollTo(0, 0);
  if (a === "zoom") {
    resize(i);
    return;
  }
  if (a === "pause" && !q('.clock use[href="#pause"]')) {
    $("when").value = el.textContent.match(/\d\d:\d\d:\d\d/)[0];
    $("timebox").showModal();
    return;
  }
  call(a, i, 0);
  if (a === "pick") $("detail").scrollTop = 0;
  if (["more", "metric", "detail", "scope", "page"].includes(a))
    $("ranking").scrollIntoView({ block: "start" });
  else if (["overview", "focus", "expand", "live"].includes(a))
    window.scrollTo(0, 0);
}
const pending = new Map();
let receive, latest;
async function request(key, path, pages) {
  pending.get(key)?.abort();
  if (!path) {
    pending.delete(key);
    return;
  }
  const controller = new AbortController();
  pending.set(key, controller);
  try {
    const rows = [];
    for (let page = 0; page < pages; page++) {
      const paged = key !== "status" && !path.includes("&limit=");
      const suffix = paged
        ? "&limit=500" + (page ? "&offset=" + page * 500 : "")
        : "";
      const res = await fetch("/api/history/" + path + suffix, {
        signal: controller.signal,
        cache: "no-store",
      });
      const raw = await res.text();
      if (pending.get(key) !== controller) return;
      if (!res.ok || key === "status") {
        receive(key, raw, res.status);
        return;
      }
      const batch = JSON.parse(raw).rows;
      rows.push(...batch);
      if (!paged || batch.length < 500) {
        receive(key, JSON.stringify(rows), 200);
        return;
      }
    }
    receive(key, JSON.stringify(rows), 206);
  } catch (error) {
    if (controller.signal.aborted) return;
    console.error(error);
    receive(key, "", 0);
  } finally {
    if (pending.get(key) === controller) pending.delete(key);
  }
}
const profile = location.hash === "#profile";
const elapsed = [];
function deliver() {
  if (!touched && latest != null) {
    const value = latest;
    latest = null;
    const start = performance.now();
    receive(value ? "live" : "offline", value, value ? 200 : 0);
    if (profile && value) {
      const nodes = document.querySelectorAll(".node").length;
      if (!nodes) return;
      const end = $("stage").getBoundingClientRect().bottom;
      if (end > 0) {
        elapsed.push(performance.now() - start);
        if (elapsed.length > 60) elapsed.shift();
        const sorted = [...elapsed].sort((a, b) => a - b);
        $("zone").textContent =
          "DOM p95 " +
          sorted[Math.floor(sorted.length * 0.95)].toFixed(1) +
          " ms · n=" +
          elapsed.length;
      }
    }
  }
}
const ui = {
  request,
  encode: encodeURIComponent,
  stamp: (s) =>
    new Date(Number(s) * 1000).toLocaleTimeString("zh-CN", { hour12: false }),
  paint(id, str) {
    if (id === "shell") {
      document.body.className = str;
      return;
    }
    const e = $(id);
    if (!e) return;
    if (e._html === str) return;
    e._html = str;
    const top = e.scrollTop;
    if (e.contains(document.activeElement)) {
      const d = document.activeElement.dataset;
      focus = d.action
        ? "#" +
          id +
          ' [data-action="' +
          d.action +
          '"]' +
          (d.i != null ? '[data-i="' + d.i + '"]' : "")
        : document.activeElement.id
          ? "#" + document.activeElement.id
          : null;
    }
    e.innerHTML = str;
    e.scrollTop = top;
  },
  field: (id) => $(id).value.trim(),
  sync() {
    layout();
    if (focus) {
      q(focus)?.focus({ preventScroll: true });
      focus = null;
    }
    const p = $("popup");
    if (p.innerHTML && !p.open) p.showModal();
    if (!p.innerHTML && p.open) p.close();
  },
  start(cb, reply) {
    call = cb;
    receive = reply;
    icons();
    $("zone").textContent = Intl.DateTimeFormat().resolvedOptions().timeZone;
    $("timebox").onclose = () => {
      const box = $("timebox");
      if (box.returnValue === "go") {
        const t = new Date(),
          now = Date.now();
        t.setHours(0, 0, $("when").valueAsNumber / 1000, 0);
        if (+t > now) t.setDate(t.getDate() - 1);
        call("time", Math.floor(+t / 1000), 0);
      }
      box.returnValue = "";
    };
    $("popup").oncancel = () => call("dismiss", 0, 0);
    let timer;
    for (const id of ["quality", "agentFilter", "min", "search"])
      $(id).oninput = () => {
        clearTimeout(timer);
        timer = setTimeout(() => call("search", 0, 0), 120);
      };
    const source = new EventSource("/events/summary");
    source.onmessage = (e) => {
      latest = e.data;
      deliver();
    };
    source.onerror = () => {
      latest = "";
      deliver();
    };
  },
};
document.addEventListener("click", (e) => {
  if (skip) {
    skip = false;
    return;
  }
  const el = e.target.closest("[data-action]");
  if (el) act(el);
});
document.addEventListener("keydown", (e) => {
  if (e.target.matches("input,select") || $("popup").open) return;
  if (e.key === "Escape") {
    call("dismiss", 0, 0);
    call("close", 0, 0);
  }
  if (e.key === "/") {
    e.preventDefault();
    $("search").focus();
  }
  if (["ArrowLeft", "ArrowRight"].includes(e.key)) {
    e.preventDefault();
    call("step", e.key === "ArrowLeft" ? -1 : 1, 0);
  }
  if (e.key === "Enter" && e.target.matches("g[data-action]")) act(e.target);
});
function fraction(e) {
  const b = $("graph").getBoundingClientRect();
  return Math.min(
    10000,
    Math.max(0, Math.round(((e.clientX - b.left) * 10000) / b.width)),
  );
}
document.addEventListener("pointerdown", (e) => {
  touched = true;
  skip = false;
  if (e.target.closest("#graph") && !e.target.closest("button")) {
    drag = { graph: true, x: fraction(e) };
    $("graph").setPointerCapture(e.pointerId);
    return;
  }
  const map = e.target.closest("#map");
  if (!map) return;
  if (e.target.closest(".tools")) return;
  const node = e.target.closest(".node"),
    id = node?.dataset.node;
  const [x, y] = node
    ? [
        node.transform.baseVal[0].matrix.e + 88,
        node.transform.baseVal[0].matrix.f +
          Number(node.firstElementChild.getAttribute("height")) / 2,
      ]
    : [dx, dy];
  drag = {
    id,
    x,
    y,
    l: e.clientX,
    t: e.clientY,
    scale: map.getScreenCTM().a * (node ? zoom : 1),
  };
});
document.addEventListener("pointermove", (e) => {
  if (drag?.graph || (!drag && e.target.closest("#graph"))) {
    const x = fraction(e);
    call("hover", x, 0);
    const tip = $("tip");
    tip.style.left = "clamp(80px," + x / 100 + "%,calc(100% - 80px))";
    if (drag) {
      $("brush").style.cssText =
        "left:" +
        Math.min(x, drag.x) / 100 +
        "%;width:" +
        Math.abs(x - drag.x) / 100 +
        "%";
    }
    return;
  }
  if (!drag) return;
  const a = (e.clientX - drag.l) / drag.scale,
    b = (e.clientY - drag.t) / drag.scale;
  if (Math.abs(a) + Math.abs(b) < 4) return;
  skip = true;
  if (drag.id != null) {
    if (positions.size >= 512) positions.delete(positions.keys().next().value);
    positions.set(drag.id, [drag.x + a, drag.y + b]);
  } else {
    dx = drag.x + a;
    dy = drag.y + b;
  }
  layout();
});
document.addEventListener("pointerup", (e) => {
  touched = false;
  if (drag?.graph) call("brush", drag.x, fraction(e));
  drag = null;
  setTimeout(deliver, 50);
});
document.addEventListener("pointercancel", () => {
  drag = null;
  touched = false;
  deliver();
});
document.addEventListener(
  "wheel",
  (e) => {
    if (e.target.closest("#map")) {
      e.preventDefault();
      resize(-Math.sign(e.deltaY));
    }
  },
  { passive: false },
);
try {
  const { instance } = await WebAssembly.instantiateStreaming(
    fetch("/web.wasm"),
    { ui, dom },
    { builtins: ["js-string"], importedStringConstants: "_" },
  );
  instance.exports._start();
} catch (e) {
  console.error(e);
  $("app").textContent = "请使用支持 Wasm-GC 的新版浏览器打开。" + e;
}
window.addEventListener("resize", layout);
