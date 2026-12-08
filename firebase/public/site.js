// ONEWAY site: mobile menu, live accessibility tools (font scale, high contrast,
// voice reader), interactive Egyptian assistant demo, and gentle scroll reveal.
(function () {
  var root = document.documentElement;

  // 1. Mobile navigation drawer
  var toggle = document.querySelector('.nav-toggle');
  var nav = document.getElementById('site-nav');
  if (toggle && nav) {
    function closeNav() {
      nav.classList.remove('open');
      toggle.setAttribute('aria-expanded', 'false');
    }
    toggle.addEventListener('click', function () {
      var open = nav.classList.toggle('open');
      toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
    nav.addEventListener('click', function (e) {
      if (e.target.tagName === 'A') closeNav();
    });
    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && nav.classList.contains('open')) {
        closeNav();
        toggle.focus();
      }
    });
  }

  // 2. Live accessibility preferences (persisted across pages)
  function safeStorageGet(key) {
    try { return window.localStorage.getItem(key); } catch (_) { return null; }
  }
  function safeStorageSet(key, val) {
    try { window.localStorage.setItem(key, val); } catch (_) {}
  }

  var fontBtn = document.getElementById('btn-font');
  var contrastBtn = document.getElementById('btn-contrast');

  function applyLargeText(enabled) {
    root.classList.toggle('large-text', enabled);
    if (fontBtn) fontBtn.setAttribute('aria-pressed', enabled ? 'true' : 'false');
    safeStorageSet('oneway_large_text', enabled ? '1' : '0');
  }

  function applyHighContrast(enabled) {
    root.classList.toggle('high-contrast', enabled);
    if (contrastBtn) contrastBtn.setAttribute('aria-pressed', enabled ? 'true' : 'false');
    safeStorageSet('oneway_high_contrast', enabled ? '1' : '0');
  }

  if (safeStorageGet('oneway_large_text') === '1') applyLargeText(true);
  if (safeStorageGet('oneway_high_contrast') === '1') applyHighContrast(true);

  if (fontBtn) {
    fontBtn.addEventListener('click', function () {
      applyLargeText(!root.classList.contains('large-text'));
    });
  }
  if (contrastBtn) {
    contrastBtn.addEventListener('click', function () {
      applyHighContrast(!root.classList.contains('high-contrast'));
    });
  }

  // 3. Interactive Egyptian Voice Assistant demo
  var demoContainer = document.getElementById('demo-messages');
  var demoStatus = document.getElementById('demo-status');
  var demoChips = document.querySelectorAll('.demo-chip');
  var demoTimer = null;

  var DEMOS = {
    hospital: {
      user: 'عايز مستشفى قريبة فيها رامب',
      bot: 'بص يا سيدي، أقرب مستشفى مجهزة ليك على بعد حوالي كيلو، وفيها منحدر وأسانسير واسع وحمام مجهز ومفحوصة ميدانياً من فريقنا. تحب أفتحلك الطريق ليها ولا تشوف تفاصيلها؟',
      actions: ['وريني الطريق', 'تفاصيل المكان', 'احفظها في المفضلة'],
    },
    mall: {
      user: 'مول مصر فيه حمام مجهز؟',
      bot: 'أيوه يا سيدي، مول مصر في 6 أكتوبر فيه مدخل بدون درجات ومنحدر وأسانسيرات واسعة وحمام مجهز وموقف سيارات. تحب تتصل بيهم ولا أوديك على الخريطة؟',
      actions: ['افتح الطريق', 'اتصل بالمكان', 'قارن مع مول تاني'],
    },
    settings: {
      user: 'كبّر الخط وشغّل الوضع الليلي',
      bot: 'حاضر من عيني! كبّرتلك الخط شوية وشغّلتلك الوضع الليلي عشان القراءة تبقى أريح لعينك. محتاج أظبّطلك حاجة تانية؟',
      actions: ['تراجع للخط الطبيعي', 'شغّل التباين العالي'],
    },
  };

  function renderDemo(key) {
    var item = DEMOS[key];
    if (!item || !demoContainer) return;
    if (demoTimer) window.clearTimeout(demoTimer);

    demoChips.forEach(function (c) {
      c.classList.toggle('is-active', c.getAttribute('data-demo') === key);
    });

    demoContainer.innerHTML = '';
    var userDiv = document.createElement('div');
    userDiv.className = 'chat-msg user';
    userDiv.textContent = item.user;
    demoContainer.appendChild(userDiv);

    if (demoStatus) demoStatus.textContent = 'ثواني بشوفلك...';

    demoTimer = window.setTimeout(function () {
      var botDiv = document.createElement('div');
      botDiv.className = 'chat-msg bot';
      botDiv.appendChild(document.createTextNode(item.bot));

      var actionsDiv = document.createElement('div');
      actionsDiv.className = 'chat-actions';
      item.actions.forEach(function (label) {
        var span = document.createElement('span');
        span.textContent = label;
        actionsDiv.appendChild(span);
      });
      botDiv.appendChild(actionsDiv);
      demoContainer.appendChild(botDiv);
      if (demoStatus) demoStatus.textContent = 'جاهز أسمعك • تجربة تفاعلية';
    }, 280);
  }

  demoChips.forEach(function (chip) {
    chip.addEventListener('click', function () {
      renderDemo(chip.getAttribute('data-demo'));
    });
  });

  // 4. Gentle scroll reveal (content stays visible without JS or with reduced motion)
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
    }, { rootMargin: '0px 0px -6% 0px' });
    items.forEach(function (el) {
      el.classList.add('reveal');
      io.observe(el);
    });
  }

  // 5. "Listen to this page" reader (for visitors who prefer audio)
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
      u.rate = 0.98;
      var voices = window.speechSynthesis.getVoices();
      var ar = voices.find(function (v) { return /^ar-eg/i.test(v.lang); }) ||
        voices.find(function (v) { return /^ar/i.test(v.lang); });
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
