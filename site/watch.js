// The playable watch and the drawings' stop button. The page is whole without this file: its markup already
// shows the warm-up screen, and the buttons below the watch stay hidden until this runs.
// The labels are the watch's own (watch/source/WorkoutView.mc), in French without accents. The loads come from
// the page (site/site.json) and are invented.
(function () {
  'use strict';
  var still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var page = document.querySelector('[data-wtfo-page]');
  var root = page && page.querySelector('[data-wtfo-watch]');
  if (!root) return;

  function part(name) { return root.querySelector('[data-k="' + name + '"]'); }
  function mmss(s) { s = Math.max(0, Math.floor(s)); return Math.floor(s / 60) + ':' + ('0' + (s % 60)).slice(-2); }
  function kg(v) { return String(Math.round(v * 10) / 10); }
  function line(cls, text) {
    var el = document.createElement('div');
    el.className = cls;
    el.textContent = text;
    return el;
  }

  var face = part('face'), ring = part('ring'), clock = part('clock'), stack = part('stack'), hint = part('hint');
  var keys = part('keys'), draw = part('draw'), status = part('status');
  var pauseKey = keys.querySelector('[data-key="pause"]');
  // The first screen is the one the page already shows: its name, countdown and hint are read from the markup.
  var warm = { name: stack.firstElementChild.textContent, hint: hint.textContent, clock: Number(root.getAttribute('data-clock')), left: Number(root.getAttribute('data-left')) };
  var m = {
    step: 0, clock: warm.clock, left: warm.left, total: warm.left, pose: 1, sets: 0, idle: 0, reps: 7,
    pull: Number(root.getAttribute('data-pull')), bench: Number(root.getAttribute('data-bench')),
    // The autopilot of the project's demo build: it moves on every 3 s until someone takes the buttons.
    auto: !still, running: !still
  };

  // A ramp-up set at half the day's load, rounded down to what a pair of dumbbells can make (2 kg steps).
  function ramp() { return Math.floor(m.bench * 0.5 / 2) * 2; }

  var screens = [
    function () { return { ring: 'green', timer: warm.left, hint: warm.hint, warm: true }; },
    function () { return { hint: '+/- charge', adjust: 'bench', lines: [['l-xt c-o', 'A1 Montee 1/3'], ['l-s c-w', 'Developpe couche halteres'], ['l-m c-w', kg(ramp()) + ' kg/main x6'], ['l-xt c-gy', '50% de ' + kg(m.bench) + ' kg/main']] }; },
    function () { return { hint: '+/- poids', adjust: 'pull', lines: [['l-xt c-o l-pad', 'A1a Superset tour 1/3'], ['l-s c-w', 'Tractions lestees'], ['l-m c-w', '5-7 reps'], ['l-m c-w', '+' + kg(m.pull) + ' kg'], ['l-xt c-gy', 'RIR 2-3']] }; },
    function () { return { hint: 'START ok', adjust: 'reps', lines: [['l-xt c-o', 'Reps faites ?'], ['l-xt c-w', 'Tractions lestees'], ['l-hot c-w', String(m.reps)], ['l-xt c-gy', 'cible 5-7 @ +' + kg(m.pull) + ' kg']] }; },
    function () { return { ring: 'blue', timer: 45, hint: '', adjust: 'rest', lines: [['l-xt c-b', 'REPOS'], ['l-hot c-w', mmss(m.left)], ['l-xt c-gy', 'Superset, reste 5 series'], ['l-xt c-w', 'Developpe couche halteres'], ['l-xt c-w', kg(m.bench) + ' kg/main x6-8']] }; },
    function () { return { hint: '+/- poids', adjust: 'bench', lines: [['l-xt c-o l-pad', 'A1b Superset tour 1/3'], ['l-s c-w', 'Developpe couche halteres'], ['l-m c-w', '6-8 reps'], ['l-m c-w', kg(m.bench) + ' kg/main'], ['l-xt c-gy', 'RIR 2-3']] }; },
    function () { return { hint: 'START enregistrer', lines: [['l-s c-g', 'Seance terminee'], ['l-m c-w', mmss(m.clock)], ['l-xt c-gy', m.sets + ' series']] }; }
  ];

  function said(s) {
    var words = Array.prototype.map.call(stack.children, function (el) { return el.textContent; });
    if (s.hint) words.push(s.hint);
    return words.filter(Boolean).join(', ');
  }

  function paint() {
    var s = screens[m.step]();
    face.setAttribute('data-ring', s.ring || 'none');
    if (s.timer) ring.setAttribute('stroke-dasharray', (100 * m.left / m.total).toFixed(2) + ' 100');
    clock.textContent = mmss(m.clock);
    hint.textContent = s.hint;
    if (s.warm) {
      Array.prototype.forEach.call(draw.querySelectorAll('img'), function (img) { img.hidden = img.getAttribute('data-pose') !== String(m.pose); });
      stack.replaceChildren(line('l-s c-w', warm.name), draw, line('l-mild c-g', mmss(m.left)));
    } else {
      stack.replaceChildren.apply(stack, s.lines.map(function (l) { return line(l[0], l[1]); }));
    }
    face.setAttribute('aria-label', root.getAttribute('data-label') + said(s));
    return s;
  }

  function enter(i) {
    m.step = i % screens.length;
    if (m.step === 0) { m.clock = warm.clock; m.sets = 0; }
    var s = screens[m.step]();
    if (s.timer) { m.total = s.timer; m.left = s.timer; }
    m.idle = 0;
    return paint();
  }

  // START on the reps screen and on the second exercise logs a set, as the session's end screen counts them.
  function next() {
    if (m.step === 3 || m.step === 5) m.sets += 1;
    return enter(m.step + 1);
  }

  function adjust(d) {
    var a = screens[m.step]().adjust;
    if (a === 'pull') m.pull = Math.max(0, Math.min(40, m.pull + d * 2.5));
    else if (a === 'bench') m.bench = Math.max(4, Math.min(60, m.bench + d * 2));
    else if (a === 'reps') m.reps = Math.max(0, Math.min(30, m.reps + d));
    else if (a === 'rest') { m.left = Math.max(0, Math.min(300, m.left + d * 15)); m.total = Math.max(m.total, m.left); }
    return paint();
  }

  function buzz() {
    if (still) return;
    root.classList.remove('is-buzz');
    void root.offsetWidth;   // restarts the animation when two timers end in a row
    root.classList.add('is-buzz');
  }

  function setRunning(on) {
    m.running = on;
    pauseKey.textContent = pauseKey.getAttribute(on ? 'data-pause' : 'data-play');
  }

  keys.addEventListener('click', function (e) {
    var key = e.target.closest('button');
    if (!key) return;
    var k = key.getAttribute('data-key');
    if (k === 'pause') { setRunning(!m.running); if (m.running) m.auto = true; return; }
    m.auto = false;
    // Said aloud only after a press: a screen reader hears the new screen, never the countdown ticking.
    status.textContent = said(k === 'start' ? next() : adjust(k === 'up' ? 1 : -1));
  });

  setInterval(function () {
    if (!m.running || document.hidden) return;
    m.clock += 1; m.idle += 1;
    var s = screens[m.step]();
    if (s.warm) m.pose = m.pose % draw.querySelectorAll('img').length + 1;
    if (s.timer) {
      m.left -= 1;
      if (m.left <= 0) { buzz(); next(); return; }
    }
    if (m.auto && m.idle >= 3) { next(); return; }
    paint();
  }, 1000);

  keys.hidden = false;
  part('help').hidden = false;
  setRunning(m.running);
  page.classList.add('is-live');
  paint();

  var artKey = page.querySelector('[data-key="art"]');
  if (artKey && !still) {
    artKey.parentNode.hidden = false;
    artKey.addEventListener('click', function () {
      var stop = !page.classList.contains('is-still');
      page.classList.toggle('is-still', stop);
      artKey.textContent = artKey.getAttribute(stop ? 'data-go' : 'data-stop');
    });
  }
})();
