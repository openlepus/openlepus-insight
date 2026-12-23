const byId = id => document.getElementById(id);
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
    const node = tag === "svg" || current().namespaceURI === svgNS
      ? document.createElementNS(svgNS, tag) : document.createElement(tag);
    current().append(node);
    stack.push(node);
  },
  attr(name, value) { current().setAttribute(name, value); },
  text(value) { current().append(document.createTextNode(value)); },
  pop() { stack.pop(); },
  commit() {
    const active = root.contains(document.activeElement) && document.activeElement.dataset;
    const top = root.scrollTop;
    root.replaceChildren(stack.pop());
    root.scrollTop = top;
    if (active) {
      for (const name of ["index", "step"]) {
        if (active[name] != null)
          root.querySelector('[data-' + name + '="' + active[name] + '"]')?.focus({preventScroll:true});
      }
    }
  },
  set(id, value) { byId(id).textContent = value; },
  connected(online) { byId("state").className = online ? "green" : "orange"; },
  points(id, value) { byId(id).setAttribute("points", value); },
  stamp(s) { return new Date(Number(s)*1000).toLocaleTimeString("zh-CN",{hour12:false}); },
  select(index, reset) {
    byId("choose").value = String(index);
    if (!reset) return;
    const svg = byId("diagram"), info = byId("inspect");
    info.scrollTop = 0;
    const selected = svg.querySelector(".selected");
    if (selected) {
      const a = selected.getBoundingClientRect(), b = svg.getBoundingClientRect();
      svg.scrollLeft += a.left-b.left+(a.width-b.width)/2;
      svg.scrollTop += a.top-b.top+(a.height-b.height)/2;
    }
    if (innerWidth < 800) info.scrollIntoView({block:"nearest"});
  },
  listen(pick, update, offline) {
    const choose = e => {
      const item = e.target.closest("[data-index]");
      if (item) { e.preventDefault(); pick(+item.dataset.index); }
    };
    byId("diagram").onclick = choose;
    byId("diagram").onkeydown = e => { if (e.key === " " || e.key === "Enter") choose(e); };
    byId("choose").onchange = e => pick(+e.target.value);
    byId("inspect").onclick = e => {
      const item = e.target.closest("[data-step]");
      if (item) pick(+item.dataset.step);
    };
    const stream = new EventSource("/events");
    stream.onmessage = e => update(e.data);
    stream.onerror = () => offline();
  }
};

try {
  const {instance} = await WebAssembly.instantiateStreaming(fetch("/web.wasm"), {dom},
    {builtins:["js-string"], importedStringConstants:"_"});
  instance.exports._start();
} catch (error) {
  byId("app").textContent = "无法加载界面，请检查网络及浏览器 Wasm-GC 支持。";
  console.error(error);
}
