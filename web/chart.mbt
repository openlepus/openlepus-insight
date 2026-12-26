///|
fn action(a : String, i : Int32) -> String {
  "data-action='\{a}' data-i='\{i}'"
}

///|
fn btn(a : String, i : Int32, text : String, on~ : Bool = false) -> String {
  let c = if on { "on" } else { "" }
  "<button class='\{c}' \{action(a,i)}>\{text}</button>"
}

///|
fn icon(id : String) -> String {
  "<svg class='icon' aria-hidden='true'><use href='#\{id}'/></svg>"
}

///|
fn tool(a : String, i : Int32, name : String, label : String) -> String {
  "<button class='tool' title='\{label}' aria-label='\{label}' \{action(a,i)}>\{icon(name)}</button>"
}

///|
fn label() -> String {
  if range() {
    "\{clock(first())} – \{clock(s.to)}"
  } else if old() {
    "\{clock(first())} – \{clock(s.to)}"
  } else {
    clock(s.to)
  }
}

///|
fn chart() -> String {
  let mut tabs = ""
  for i, w in [60, 300, 900, 1800, 86400] {
    tabs += btn(
      "span",
      w,
      ["1 分", "5 分", "15 分", "30 分", "24 时"][i],
      on=s.span == w,
    )
  }
  let steps = s.span / bucket()
  let start = s.end - s.span + 1
  let vals = []
  let mut maxv = 0UL
  let mut maxat = start
  let extra = StringBuilder()
  let mut ceiling = 1UL
  for k in 0..<steps {
    let t = start + (k + 1) * bucket() - 1
    if series().get(t) is Some(v) && v.observed > 0 {
      if v.peak > maxv {
        maxv = v.peak
        maxat = v.peak_ts
      }
      ceiling = ceiling
        .max(v.peak)
        .max(if s.raw && !old() { v.raw } else { 0UL })
      vals.push(
        (v.peak, v.raw, v.observed, (v.tx + v.rx) / v.observed.to_uint64()),
      )
      if v.observed < bucket() || (v.flags & 8) != 0 {
        extra.write_string(
          "<rect x='\{k*1200/steps}' width='\{(1200/steps).max(1)}' height='100' fill='#f2a51d36'/>",
        )
      }
    } else {
      vals.push((0UL, 0UL, 0, 0UL))
    }
  }
  fn percent(v : UInt64) -> Int32 {
    (v.to_double() / ceiling.to_double() * 100.0).to_int()
  }
  let mut hole = -1
  let path = StringBuilder()
  let meanline = StringBuilder()
  let rawline = StringBuilder()
  let fill = StringBuilder()
  let mut prev = false
  for k, v in vals {
    let x = k * 1200 / (steps - 1)
    let y = 100 - percent(v.0)
    let z = if s.raw && !old() { 100 - percent(v.1) } else { 100 }
    if v.2 == 0 {
      if hole < 0 {
        hole = x
      }
      prev = false
      continue
    }
    if hole >= 0 {
      extra.write_string(
        "<rect x='\{hole}' width='\{x-hole}' height='100' fill='url(#hatch)'/>",
      )
      hole = -1
    }
    let m = if prev { "L" } else { "M" }
    path.write_string("\{m}\{x} \{y}")
    meanline.write_string("\{m}\{x} \{100-percent(v.3)}")
    rawline.write_string("\{m}\{x} \{z}")
    if !prev {
      fill.write_string("M\{x} 100")
    }
    fill.write_string("L\{x} \{y}")
    if k == steps - 1 || vals[k + 1].2 == 0 {
      fill.write_string("L\{x} 100Z")
    }
    prev = true
  }
  if hole >= 0 {
    extra.write_string(
      "<rect x='\{hole}' width='\{1200-hole}' height='100' fill='url(#hatch)'/>",
    )
  }
  let mut ticks = ""
  for i in 0..<7 {
    let t = start + i * (s.span - 1) / 6
    ticks += "<span>\{clock(t)}</span>"
  }
  let x = (s.from - start) * 1200 / (s.span - 1)
  let w = (s.to - s.from) * 1200 / (s.span - 1)
  if !s.live {
    extra.write_string(
      "<rect x='\{x}' width='\{w}' height='100' fill='#0c9a8d22' stroke='#09877f'/><path d='M\{x} 0V100' stroke='#116f68' stroke-width='2'/>",
    )
  }
  let axis = Array::makei(4, i => {
    "<span>\{fmt(if i==0{ceiling}else{ceiling/3UL*(3-i).to_uint64()})}</span>"
  }).join("")
  let mean = if old() {
    "<path d='\{meanline.to_string()}' stroke='#416fc2' stroke-width='1.4'/>"
  } else {
    ""
  }
  let raw = if s.raw && !old() {
    "<path d='\{rawline.to_string()}' stroke='#ef9946'/>"
  } else {
    ""
  }
  let step = if s.live {
    ""
  } else {
    tool("step", -1, "left", "向前一步") +
    tool("step", 1, "right", "向后一步")
  }
  let live = if s.live { "<i></i>实时" } else { "返回实时" }
  let mode = if s.live {
    ""
  } else if range() {
    "区间"
  } else if old() {
    "分钟"
  } else {
    "历史"
  }
  let peakx = (maxat - start) * 100 / (s.span - 1)
  let peaky = percent(maxv)
  let t = label()
  let time = if old() { "分钟峰值 · 蓝线均值" } else { "去重流量" }
  (
    $|<div class="timebar"><strong>流量趋势</strong><span class="legend"><b></b>\{time}</span><button style="display:\{if old(){"none"}else{"inline-flex"}}" class="raw \{if s.raw {"on"}else{""}}" data-action="raw">原始观测</button><div class="gap"></div><div class="segments">\{tabs}</div><div class="clock">\{step}<button data-action="pause" title="暂停或定位到指定时间">\{mode} \{t} \{if s.live {icon("pause")}else{icon("clock")}}</button></div><button class="live" data-action="live">\{live}</button></div>
    $|<div class="plot"><div class="yaxis">\{axis}</div><div class="graph" id="graph" tabindex="0" aria-label="流量趋势，点击定位，拖动选择区间，方向键逐秒查看">
    $|<svg viewBox="0 0 1200 100" preserveAspectRatio="none" fill="none"><defs><linearGradient id="fade" x2="0" y2="1"><stop stop-color="#0db39b" stop-opacity=".38"/><stop offset="1" stop-color="#0db39b" stop-opacity=".035"/></linearGradient><pattern id="hatch" width="6" height="6" patternUnits="userSpaceOnUse"><path d="M0 6L6 0" stroke="#b4c1cd"/></pattern></defs>
    $|<path d="M0 1H1200 M0 33H1200 M0 66H1200 M0 99H1200" stroke="#dfe7ed" stroke-dasharray="4 4"/><path fill="url(#fade)" d="\{fill.to_string()}"/>\{raw}<path d="\{path.to_string()}" stroke="#009982" stroke-width="2" stroke-linejoin="round" vector-effect="non-scaling-stroke"/>\{mean}\{extra.to_string()}</svg>
    $|<button class="peak" title="定位峰值" style="display:\{if maxv==0UL{"none"}else{"inline-flex"}};left:clamp(45px,\{peakx}%,calc(100% - 45px));bottom:\{peaky}%" \{action("peak",maxat)}>\{fmt(maxv)}</button><div id="brush"></div><div id="tip"></div><div class="ticks">\{ticks}</div></div></div>
  )
}

///|
fn moment(x : Int32) -> Int32 {
  let start = s.end - s.span + 1
  let v = start + ((s.span - 1) * x + 5000) / 10000
  if old() {
    start + ((v - start) / 60 + 1) * 60 - 1
  } else {
    v
  }
}

///|
fn hover(x : Int32) -> Unit {
  let t = moment(x)
  let desc = if series().get(t) is Some(p) && p.observed > 0 {
    if old() {
      "均值 \{fmt((p.tx+p.rx)/p.observed.to_uint64())}/s · 峰值 \{fmt(p.peak)}/s · \{clock(p.peak_ts)}"
    } else {
      "\{fmt(p.tx)}/s"
    }
  } else {
    "无观测"
  }
  paint("tip", clock(t) + "　" + desc)
}

///|
fn spark() -> String {
  let mut hi = 1UL
  let mut a = ""
  let mut b = ""
  let mut prev = false
  let t = s.to
  for k in 0..<80 {
    if s.points.get(t - k * bucket()) is Some(v) {
      hi = hi.max(v.tx).max(v.rx)
    }
  }
  for k in 0..<80 {
    guard s.points.get(t - (79 - k) * bucket()) is Some(v) else {
      prev = false
      continue
    }
    let m = if prev { "L" } else { "M" }
    let h = if s.mirror { 37.0 } else { 73.0 }
    let base = if s.mirror { 40 } else { 78 }
    let y = (v.tx.to_double() * h / hi.to_double()).to_int()
    let z = (v.rx.to_double() * h / hi.to_double()).to_int()
    a += "\{m}\{k*4} \{base-y}"
    b += "\{m}\{k*4} \{base+(if s.mirror{z}else{-z})}"
    prev = true
  }
  if a == "" {
    return "<small>暂无趋势 \{s.series_error}</small>"
  }
  "<svg class='spark' viewBox='0 0 316 80' preserveAspectRatio='none' fill='none'><path d='M0 40H316' stroke='#d7e2e8' stroke-dasharray='3 3'/><path d='\{a}' stroke='#009b85' stroke-width='2'/><path d='\{b}' stroke='#4878e2' stroke-width='2'/></svg>"
}
