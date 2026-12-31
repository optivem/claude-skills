// The phone view and the measurements of /optivem:ux-review (optivem/claude-skills#1012). Run this whole file in a page
// of the reviewed app (the browser's JavaScript tool), then call:
//   await uxView.phone(url)   lay a 390 px wide frame with that page of the app over the tab; the window keeps its size.
//                             Returns {framed, width} or {framed: false, reason} (the app refuses to be framed).
//   uxView.measure(view)      view is 'desktop' (the page itself, no frame, 1024 px or wider) or 'phone' (the frame, or
//                             the page itself in a window of 420 px or less). Anything else is an Error, never other
//                             numbers: so is a frame whose later load was refused, until phone() or close(). Elements
//                             are named by tag, id and class only, never by their text. Lengths in CSS px, at most 25
//                             per list.
//   uxView.close()            remove the frame, before the next desktop screen.
// It only reads the app: nothing is clicked, typed, saved or sent.
window.uxView = (function () {
  var ID = 'ux-phone-frame', WIDTH = 390, CAP = 25;
  var frame = null, lost = ''; // the frame phone() succeeded with, and why a later load in it lost the view
  function close() {
    var old = document.getElementById(ID);
    if (old) old.remove();
    frame = null;
    lost = '';
  }
  function unreadable(f) { // A refused frame holds the browser's own error page, which this page may not read.
    var d = null;
    try { d = f.contentDocument; } catch (x) { d = null; }
    return !d || !d.body ? 'the app refuses to be framed, or the url is on another origin' : '';
  }
  function phone(url) {
    close();
    var f = document.createElement('iframe');
    f.id = ID;
    // No top navigation: a page that breaks out of frames would otherwise leave the tab.
    f.setAttribute('sandbox', 'allow-scripts allow-same-origin allow-forms');
    f.style.cssText = 'position:fixed;left:0;top:0;border:0;background:#fff;z-index:2147483647;width:' + WIDTH +
      'px;height:' + Math.min(844, window.innerHeight) + 'px';
    return new Promise(function (done) {
      var timer = setTimeout(function () { no('the page did not load in 15s'); }, 15000);
      function no(reason) { clearTimeout(timer); f.remove(); done({ framed: false, reason: reason }); }
      f.onload = function () {
        var reason = unreadable(f);
        if (frame === f) { // a later load: keep why, so measure() never answers with the tab's numbers
          if (reason) { lost = reason; f.remove(); }
          return;
        }
        if (reason) return no(reason);
        if (f.contentDocument.URL === 'about:blank') return;
        clearTimeout(timer);
        frame = f;
        done({ framed: true, width: f.contentWindow.innerWidth });
      };
      f.src = url;
      document.documentElement.appendChild(f);
    });
  }
  function name(e) {
    var parts = [];
    for (; e && e.tagName !== 'BODY' && e.tagName !== 'HTML' && parts.length < 3; e = e.parentElement) {
      var c = (e.getAttribute('class') || '').trim().split(/\s+/).filter(Boolean).slice(0, 2);
      parts.unshift(e.tagName.toLowerCase() + (e.id ? '#' + e.id : '') + c.map(function (x) { return '.' + x; }).join(''));
    }
    return parts.join(' > ') || 'body';
  }
  function list(a) { return { total: a.length, first: a.slice(0, CAP) }; }
  function target(view) { // the frame to measure, null for the page itself; an Error when that is not the view asked for
    var f = document.getElementById(ID);
    if (view !== 'desktop' && view !== 'phone') throw new Error("say which view you expect: measure('phone') or measure('desktop')");
    var why = lost || (f && unreadable(f));
    if (why) throw new Error('the phone view is lost: ' + why + '. Call uxView.phone(url) again, or uxView.close()');
    if (view === 'desktop') {
      if (f || frame) throw new Error('the phone frame is open: call uxView.close() first');
      if (window.innerWidth < 1024) throw new Error('not a desktop view: the window is ' + window.innerWidth + ' px wide');
    } else if (!f && (frame || window.innerWidth > 420)) {
      throw new Error('there is no phone view: call uxView.phone(url) first');
    }
    return f;
  }
  function measure(view) {
    var frame = target(view), doc = frame ? frame.contentDocument : document, win = doc.defaultView;
    var ctx = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
    function rgba(color) {
      ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = color; ctx.fillRect(0, 0, 1, 1);
      var p = ctx.getImageData(0, 0, 1, 1).data;
      return [p[0], p[1], p[2], p[3] / 255];
    }
    function over(top, under) { return [0, 1, 2].map(function (i) { return top[i] * top[3] + under[i] * (1 - top[3]); }); }
    function background(e) { // null: an image or gradient is behind it, so the contrast can't be computed
      var layers = [], out = [255, 255, 255];
      for (; e; e = e.parentElement) {
        var s = win.getComputedStyle(e);
        if (s.backgroundImage !== 'none') return null;
        var c = rgba(s.backgroundColor);
        if (c[3]) layers.push(c);
        if (c[3] === 1) break;
      }
      for (var i = layers.length - 1; i >= 0; i--) out = over(layers[i], out);
      return out;
    }
    function light(c) {
      var l = c.map(function (v) { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); });
      return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
    }
    var root = doc.documentElement, width = root.clientWidth;
    var wide = [], targets = [], text = [], contrast = [], unmeasured = 0;
    Array.prototype.forEach.call(doc.body.querySelectorAll('*'), function (e) {
      if (e.id === ID) return;
      var r = e.getBoundingClientRect(), s = win.getComputedStyle(e);
      if (!r.width || !r.height || s.visibility === 'hidden' || +s.opacity === 0) return;
      if (r.right > width + 1 && !(e.parentElement && e.parentElement.getBoundingClientRect().right > width + 1)) {
        wide.push({ el: name(e), past: Math.round(r.right - width) });
      }
      if (e.matches('a[href],button,input:not([type=hidden]),select,textarea,summary,[onclick],[role=button],[role=tab],[role=link],[role=checkbox],[role=switch],[role=menuitem]') && (r.width < 44 || r.height < 44)) {
        targets.push({ el: name(e), w: Math.round(r.width), h: Math.round(r.height), under24: r.width < 24 || r.height < 24, inline: s.display === 'inline' });
      }
      if (!Array.prototype.some.call(e.childNodes, function (n) { return n.nodeType === 3 && n.textContent.trim(); })) return;
      var size = parseFloat(s.fontSize);
      if (size < 12) text.push({ el: name(e), px: size });
      var bg = background(e);
      if (!bg) { unmeasured++; return; }
      var a = light(over(rgba(s.color), bg)), b = light(bg);
      var ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
      var need = size >= 24 || (size >= 18.66 && +s.fontWeight >= 700) ? 3 : 4.5;
      if (ratio < need) contrast.push({ el: name(e), ratio: Math.floor(ratio * 100) / 100, need: need });
    });
    return {
      view: { width: win.innerWidth, height: win.innerHeight, framed: !!frame },
      overflow: { page: Math.max(0, root.scrollWidth - width), elements: list(wide) },
      smallTargets: list(targets), smallText: list(text), lowContrast: list(contrast), contrastUnmeasured: unmeasured
    };
  }
  return { phone: phone, measure: measure, close: close };
})();
