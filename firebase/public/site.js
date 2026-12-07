// ONEWAY site: mobile menu, gentle reveal, and "listen to this page".
(function () {
  // Mobile menu
  var toggle = document.querySelector('.nav-toggle');
  var nav = document.getElementById('site-nav');
  if (toggle && nav) {
    toggle.addEventListener('click', function () {
      var open = nav.classList.toggle('open');
      toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
    nav.addEventListener('click', function (e) {
      if (e.target.tagName === 'A') {
        nav.classList.remove('open');
        toggle.setAttribute('aria-expanded', 'false');
      }
    });
    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && nav.classList.contains('open')) {
        nav.classList.remove('open');
        toggle.setAttribute('aria-expanded', 'false');
        toggle.focus();
      }
    });
  }

  // Gentle reveal. Content stays visible without JavaScript or with reduced motion.
  var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (!reduce && 'IntersectionObserver' in window) {
    var items = document.querySelectorAll('[data-reveal]');
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (en.isIntersecting) {
          en.target.classList.add('shown');
          io.unobserve(en.target);
        }
      });
    }, { rootMargin: '0px 0px -8% 0px' });
    items.forEach(function (el) {
      el.classList.add('reveal');
      io.observe(el);
    });
  }

  // Listen to the page (for visitors who find reading hard).
  var btn = document.querySelector('.listen');
  if (btn && 'speechSynthesis' in window) {
    btn.classList.add('ready');
    var label = btn.querySelector('span');
    var idle = label ? label.textContent : '';
    function stop() {
      window.speechSynthesis.cancel();
      btn.setAttribute('aria-pressed', 'false');
      if (label) label.textContent = idle;
    }
    btn.addEventListener('click', function () {
      if (btn.getAttribute('aria-pressed') === 'true') { stop(); return; }
      var main = document.getElementById('main');
      var parts = [];
      main.querySelectorAll('h1, h2, h3, p, li, summary').forEach(function (el) {
        if (el.closest('[lang="en"]') || el.closest('[aria-hidden="true"]')) return;
        var t = el.innerText.replace(/\s+/g, ' ').trim();
        if (t) parts.push(t);
      });
      var u = new SpeechSynthesisUtterance(parts.join('. '));
      u.lang = 'ar-EG';
      u.rate = 0.95;
      var voices = window.speechSynthesis.getVoices();
      var ar = voices.find(function (v) { return /^ar/i.test(v.lang); });
      if (ar) u.voice = ar;
      u.onend = stop;
      u.onerror = stop;
      window.speechSynthesis.cancel();
      window.speechSynthesis.speak(u);
      btn.setAttribute('aria-pressed', 'true');
      if (label) label.textContent = btn.getAttribute('data-stop-label') || idle;
    });
  }
})();
