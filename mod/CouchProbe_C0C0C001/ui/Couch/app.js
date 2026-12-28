// Player 2's half. Only draws what the script sends ("couch_ui"); the controller is read by the script.
(function () {
  'use strict';
  function el(id) { return document.getElementById(id); }
  function show(id, on) { el(id).style.display = on ? 'block' : 'none'; }
  function text(id, s) { if (el(id).textContent !== s) { el(id).textContent = s; } }
  var lastKeys = '', joined = false;
  function add(to, cls, s) { var d = document.createElement('div'); d.className = cls; if (s !== undefined) { d.textContent = s; } to.appendChild(d); return d; }
  // need wheels: a ring that empties, with our own icon inside
  var ICON = {
    Hunger: 'M7 3v5a2 2 0 0 0 4 0V3M9 10v11M17 21V3c-2 2-3 5-3 9h3',
    Hygiene: 'M12 3c3 4 6 7 6 11a6 6 0 0 1-12 0c0-4 3-7 6-11z',
    Sleep: 'M20 14A8 8 0 1 1 10 4a7 7 0 0 0 10 10z',
    Bathroom: 'M7 3h4v8h9a7 7 0 0 1-6 7v3H9v-4a6 6 0 0 1-2-4z',
    Fun: 'M12 3a9 9 0 1 0 0.01 0zM8 14a5 5 0 0 0 8 0M9 9v1M15 9v1',
    Social: 'M8 5a3 3 0 1 0 0.01 0zM2 20a6 6 0 0 1 12 0M16 6a3 3 0 1 0 0.01 0zM16 14a6 6 0 0 1 6 6',
    Recognition: 'M12 3l2.7 5.8 6.3 0.7-4.7 4.3 1.3 6.2-5.6-3.2-5.6 3.2 1.3-6.2L3 9.5l6.3-0.7z',
    Energy: 'M13 2L5 14h6l-1 8 8-12h-6z'
  };
  // queue icons, picked by words in the action's name
  var ACTS = [
    [/^co_/i, 'M4 4h16v11H11l-5 5v-5H4z'],
    [/cloth|costume|attire|outfit|dress|wear/i, 'M12 8V6.5a2 2 0 1 1 2-2M12 8L3 16v2h18v-2z'],
    [/warm_?up|squat|stretch|fitness|exercise|workout|gym|dumb|yoga|push_?up/i, 'M3 9v6M6 6v12M18 6v12M21 9v6M6 12h12'],
    [/emotion|express|laugh|cry/i, ICON.Fun],
    [/craft|carv|build|repair|fix|paint|draw|make/i, 'M4 20l9-9M11 5l8 8 2-4-6-6z'],
    [/think|idea|logic|eureka/i, 'M9 18h6M10 21h4M12 3a6 6 0 0 0-4 10.5c.8.7 1 1.5 1 2.5h6c0-1 .2-1.8 1-2.5A6 6 0 0 0 12 3z'],
    [/laundry|washer|dryer/i, 'M5 3h14v18H5zM12 9a4.5 4.5 0 1 0 0 9 4.5 4.5 0 0 0 0-9M8 6h1'],
    [/music|piano|guitar|sing|dance|instrument/i, 'M9 18V5l11-2v13M6 15a3 3 0 1 0 0 6 3 3 0 0 0 0-6M17 13a3 3 0 1 0 0 6 3 3 0 0 0 0-6'],
    [/sleep|nap|bed|rest|lie/i, ICON.Sleep], [/eat|food|cook|drink|meal|snack|fridge|kitchen/i, ICON.Hunger], [/toilet|pee/i, ICON.Bathroom],
    [/wash|shower|bath|clean|teeth|hygiene|appearance|tidy/i, ICON.Hygiene], [/phone|call/i, 'M8 2h8a1 1 0 0 1 1 1v18a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V3a1 1 0 0 1 1-1zM11 19h2'],
    [/work|job|school|study|homework|read|book|learn/i, 'M12 6c-2-2-5-2-9-2v14c4 0 7 0 9 2 2-2 5-2 9-2V4c-4 0-7 0-9 2zM12 6v14'],
    [/tv|watch|computer|game|pc/i, 'M3 5h18v11H3zM8 21h8M12 16v5'], [/walk|go|move|run|travel/i, 'M4 12h15M13 6l6 6-6 6'], [/sit|sofa|chair/i, 'M6 4v9h11M6 13v7M17 13v7'],
    [/gift|give|present/i, 'M4 10h16v11H4zM2 6h20v4H2zM12 6v15M12 6c-5 0-5-5-2-4 1 0 2 3 2 4 0-1 1-4 2-4 3-1 3 4-2 4'],
    [/co_|talk|ask|chat|tell|friend|teach|listen|social|hug|kiss|hand|speak|debate|suggest|admit|apolog|compliment/i, 'M4 4h16v11H11l-5 5v-5H4z']
  ];
  function act(name) { for (var i = 0; i < ACTS.length; i++) { if (ACTS[i][0].test(name)) { return ACTS[i][1]; } } return 'M12 4a4 4 0 1 0 0 8 4 4 0 0 0 0-8M4 21c0-5 4-7 8-7s8 2 8 7'; }
  function icon(path, colour) { return '<path d="' + path + '" transform="translate(12 12)" fill="none" stroke="' + colour + '" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>'; }
  function safe(s) { return String(s || '').replace(/&/g, '&amp;').replace(/</g, '&lt;'); }
  // button signs sit on the thing they control (player 2 only: player 1 has mouse and keyboard)
  function sign(b, cls) { return '<div class="sign ' + (cls || '') + '">' + b + '</div>'; }
  var ROUND = 2 * Math.PI * 20, last = {};
  function panel(id, p) {      // the same panel for both players
    var k = JSON.stringify(p); if (k === last[id]) { return; } last[id] = k;
    var n = (p.needs || []).map(function (x) {
      var c = x[1] < 25 ? '#ff6b6b' : x[1] < 50 ? '#ffc94a' : '#7be08a', full = Math.max(0, Math.min(100, x[1])) / 100 * ROUND;
      return '<div class="need"><svg viewBox="0 0 48 48"><circle cx="24" cy="24" r="20" fill="none" stroke="rgba(255,255,255,0.22)" stroke-width="4"/>' +
        '<circle cx="24" cy="24" r="20" fill="none" stroke="' + c + '" stroke-width="4" stroke-dasharray="' + full + ' ' + ROUND + '" transform="rotate(-90 24 24)"/>' + icon(ICON[x[0]] || ICON.Fun, x[1] < 25 ? c : '#fff') + '</svg></div>';
    }).join('');
    var u = ''; for (var i = 0; i < 5; i++) { var a = (p.queue || [])[i]; u += '<div class="slot' + (i === 0 && a ? ' now' : '') + '">' + (a === undefined ? '' : '<svg viewBox="0 0 48 48">' + icon(act(a), '#fff') + '</svg>') + (id === 'right' && i === 0 && a !== undefined ? sign('X', 'corner') : '') + '</div>'; }
    var f = (p.moods || []).map(function (x) { return '<div class="chip ' + safe(x[2]) + '">' + safe(x[0]) + (x[1] ? ' <span>' + safe(x[1]) + '</span>' : '') + '</div>'; }).join('');
    var tools = ['Bag', 'Car', 'Phone', 'Schedule'].map(function (t) { return '<div class="tool"><svg viewBox="0 0 48 48">' + icon(PAGES[t], '#fff') + '</svg></div>'; }).join('') +
      '<div class="tool wide"><svg viewBox="0 0 48 48">' + icon(PAGES.Free, '#fff') + '</svg><div class="switch' + (p.free ? ' on' : '') + '"><div class="dot"></div></div></div>' +
      (p.hope ? '<div class="tool wide hope"><svg viewBox="0 0 48 48">' + icon(ICON.Recognition, '#fff') + '</svg><div class="left">' + safe(p.hope) + '</div></div>' : '') + (id === 'right' ? sign('Y', 'inrow') : '');
    el(id).innerHTML = '<div class="tools">' + tools + '</div><div class="chips">' + f + '</div><div class="who"><div class="name">' + safe(p.name) + '</div>' + (id === 'right' ? sign('LB', 'inline') : '') + '<div class="mood">' + safe(p.mood) + '</div><div class="doing">' + safe(p.doing) + '</div></div><div class="line">' + n + '<div class="gap"></div>' + u + '</div>';
  }
  // the wheel: one slice per page, the picked one lit
  var PAGES = {
    Schedule: 'M4 6h16v14H4zM4 10h16M8 3v4M16 3v4', Hopes: ICON.Recognition, Moods: ICON.Fun,
    Skills: 'M4 20V13h4v7M10 20V8h4v12M16 20V4h4v16', Ambition: 'M5 21V4h13l-3 4 3 4H5', People: ICON.Social
  };
  PAGES.Photo = 'M4 8h4l2-3h4l2 3h4v11H4zM12 10a3 3 0 1 1 0 6a3 3 0 0 1 0-6';
  PAGES.Bag = 'M6 9h12v12H6zM9 9V6a3 3 0 0 1 6 0v3M9 14h6'; PAGES.Car = 'M4 12l2-6h12l2 6v6H4zM7 18v2M17 18v2M7 15h1M16 15h1';
  PAGES.Map = 'M3 6l6-2 6 2 6-2v14l-6 2-6-2-6 2zM9 4v14M15 6v14'; PAGES.Profile = 'M3 5h18v14H3zM8 9a2 2 0 1 1 0 4a2 2 0 0 1 0-4M5 17c0-3 6-3 6 0M14 10h5M14 14h5'; PAGES.Career = 'M3 8h18v11H3zM9 8V5h6v3M3 13h18'; PAGES.Memories = 'M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4M15 9h1'; PAGES.Business = 'M4 10h16v10H4zM3 10l2-6h14l2 6M9 20v-6h6v6'; PAGES.Build = 'M3 11l9-8 9 8M6 9v11h12V9M10 20v-6h4v6'; PAGES.Wardrobe = 'M12 8V6a2 2 0 1 1 2-2M12 8l9 7v3H3v-3z'; PAGES.Phone = 'M8 2h8v20H8zM11 19h2'; PAGES.Free = 'M9 18h6M10 21h4M12 3a6 6 0 0 0-4 10c1 1 1 2 1 3h6c0-1 0-2 1-3a6 6 0 0 0-4-10z';
  function wheel(m) {
    var n = m.rows.length, out = '', R = 226, r = 118;
    function at(a, q) { return (250 + q * Math.sin(a)).toFixed(1) + ' ' + (250 - q * Math.cos(a)).toFixed(1); }
    m.rows.forEach(function (s, i) {
      var w = 2 * Math.PI / n, a = i * w - w / 2 + 0.02, b = i * w + w / 2 - 0.02, on = i === m.at, mid = i * w, q = (R + r) / 2;
      out += '<path d="M' + at(a, r) + 'L' + at(a, R) + 'A' + R + ' ' + R + ' 0 0 1 ' + at(b, R) + 'L' + at(b, r) + 'A' + r + ' ' + r + ' 0 0 0 ' + at(a, r) + 'z" fill="' + (on ? '#4aa8ff' : 'rgba(28,32,38,0.82)') + '"/>' +
        '<g transform="translate(' + (250 + q * Math.sin(mid) - 42).toFixed(1) + ' ' + (250 - q * Math.cos(mid) - 42).toFixed(1) + ') scale(1.75)">' + icon(PAGES[s] || PAGES[s.split(' ')[0]] || act(s), '#fff') + '</g>';
    });
    el('slices').innerHTML = '<svg viewBox="0 0 500 500"><circle cx="250" cy="250" r="110" fill="rgba(28,32,38,0.82)"/>' + out + '</svg>';
    text('hubname', m.title); text('hubpick', m.rows[m.at] || '');
  }
  // Xbox signs, and what a PlayStation controller calls the same button
  var PADS = [['A', '\u00D7'], ['B', '\u25CB'], ['X', '\u25A1'], ['Y', '\u25B3'], ['LB', 'L1'], ['RB', 'R1'], ['LT', 'L2'], ['RT', 'R2'], ['LS', 'L3'], ['RS', 'R3'], ['View', 'Create']];
  var ps = false, flips;
  try { ps = window.localStorage.getItem('couch-signs') === 'ps'; } catch (e) { /* not remembered then */ }
  function signs() {
    var all = document.querySelectorAll('.sign, .cap');
    for (var i = 0; i < all.length; i++) {
      for (var k = 0; k < PADS.length; k++) {
        if (all[i].textContent === PADS[k][ps ? 0 : 1]) { all[i].textContent = PADS[k][ps ? 1 : 0]; break; }
      }
    }
  }
  function draw(d) {
    if (flips !== undefined && d.flip !== flips && d.flip) { ps = !ps; show('keys', true); setTimeout(function () { show('keys', false); }, 6000); try { window.localStorage.setItem('couch-signs', ps ? 'ps' : 'xbox'); } catch (e) { /* only until the game closes */ } }
    flips = d.flip;
    paint(d); signs();
  }
  function paint(d) {
    var n = d.news; show('news', !!n);
    if (n) {
      text('newswhat', n.stuck ? 'This version of inZOI changed something that two players need, so player 2 cannot join. Your game itself is fine.' : 'This version of inZOI changed something. Switched off for now: ' + n.text + '. Everything else keeps working.');
      text('newswhere', n.report); text('newsversion', 'Please include: game version ' + n.version + (n.stuck ? ', ' + n.text : ''));
    }
    show('undo', d.undo); el('join').style.display = d.join ? 'flex' : 'none';
    show('half', d.on); show('left', d.on && !d.phone); show('right', d.on); show('place', d.on); show('place1', d.on); show('frame1', d.on && d.map1); show('frame2', d.on && d.map2); if (!d.on) { joined = false; return; }
    text('place', d.place || ''); text('place1', d.place1 || '');
    panel('left', d.left || {}); panel('right', d.right || {});
    el('backsign').textContent = d.yback ? 'Y' : 'B';
    var m = d.menu; var round = !!(m && m.wheel); show('menu', !!m && !round); show('wheel', round); if (round) { wheel(m); } show('aim', !m && d.aim && !d.card); el('target').style.display = !m && d.target && !d.card ? 'flex' : 'none'; show('viewsign', d.on && d.map1); show('help', !!m && !d.card); show('cardhelp', d.card); var tg = d.target ? sign('A', 'inline first') + '<div>' + safe(d.target) + '</div>' + (d.aim ? sign('RS', 'inline') : '') : ''; if (tg !== last.target) { last.target = tg; el('target').innerHTML = tg; }
    el('gone').style.display = d.gone && !m && !d.card ? 'flex' : 'none'; text('gonewhat', d.gone || ''); el('gonein').style.display = d['in'] ? 'flex' : 'none';
    var k = JSON.stringify(d.keys || []);
    if (!joined) { joined = true; show('keys', true); setTimeout(function () { show('keys', false); }, 12000); }
    if (m) { show('keys', false); }
    if (!m && k !== lastKeys) { lastKeys = k; var ks = el('keys'); ks.innerHTML = ''; (d.keys || []).forEach(function (x) { var r = add(ks, 'key'); add(r, 'cap', x[0]); add(r, 'what', x[1]); }); }
    if (m && !round) {
      text('title', m.title); var r = el('rows'); r.innerHTML = '';
      m.rows.forEach(function (s, i) { add(r, i === m.at ? 'row on' : 'row', s); });
      text('count', m.count);
    }
  }
  inzoi.event.on('lua_message.couch_ui', function (data) {
    try { var d = typeof data === 'string' ? JSON.parse(data) : data; if (d && typeof d.content === 'string') { d = JSON.parse(d.content); } draw(d); }
    catch (e) { console.error('couch ' + e); }
  });
})();
