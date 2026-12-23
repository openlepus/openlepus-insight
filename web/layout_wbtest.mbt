///|
test "loopback, adjacent peers and separate components fit the diagram" {
  let h : @wire.Host = { id: "x", processes: [], ports: [], }
  let l : @wire.Link = {
    left: "x",
    right: "x",
    ab: 1UL,
    ba: 3UL,
    external: false,
    flows: [],
  }
  let f : @wire.Frame = {
    window: 1UL,
    nodes: [],
    listeners: [],
    raw: 0UL,
    unique: 0UL,
    pairs: 0,
    singles: 0,
    conflicts: 0,
    skew: 0,
    edges: [],
    hosts: [h, { ..h, id: "y", }, { ..h, id: "z", }, { ..h, id: "other", }],
    links: [
      l,
      { ..l, right: "y", },
      { ..l, right: "z", },
      { ..l, left: "y", right: "z", },
    ],
  }
  let g = layout(f)
  assert_true(
    g.ids.length() == 4 &&
    g.points[(false, "other")].y > g.points[(false, "z")].y,
  )
  for link in f.links {
    let (a, b) = ends(link)
    let (_, x, y) = path(g.points[a], g.points[b])
    assert_true(x + 53 < g.width && y >= 13 && y < g.height)
  }
}

///|
test "untrusted labels and stable identities" {
  assert_true(esc("<&\"'>") == "&lt;&amp;&quot;&#39;&gt;")
  assert_true(key((true, "foo")) != key((false, "foo")))
}
