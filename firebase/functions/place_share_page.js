const SITE_ORIGIN = "https://onewayegypt.org";
const DEFAULT_OG_IMAGE = `${SITE_ORIGIN}/icon.png`;
const ANDROID_PACKAGE = "com.onewayegypt.app";
const PLAY_STORE_URL = `https://play.google.com/store/apps/details?id=${ANDROID_PACKAGE}`;

function escapeHtml(value) {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function sanitizeHttpUrl(raw) {
  if (typeof raw !== "string") return "";
  const trimmed = raw.trim();
  if (!trimmed) return "";
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") {
      return parsed.toString();
    }
  } catch (_) {
    return "";
  }
  return "";
}

function isValidPlaceId(id) {
  if (typeof id !== "string") return false;
  const trimmed = id.trim();
  if (!trimmed || trimmed.length > 128) return false;
  if (trimmed === "." || trimmed === "..") return false;
  // Reject path separators, whitespace, and control characters.
  return /^[^\s/\\?#\u0000-\u001F\u007F]+$/.test(trimmed);
}

/**
 * Extracts a Firestore placeId from either `/place/<id>` or `/place-details?id=<id>`.
 */
function extractPlaceIdFromRequest(req) {
  const path = typeof req?.path === "string" ? req.path : "";
  const match = path.match(/^\/place\/([^/]+)\/?$/i);
  if (match && match[1]) {
    try {
      const decoded = decodeURIComponent(match[1]).trim();
      return isValidPlaceId(decoded) ? decoded : "";
    } catch (_) {
      return "";
    }
  }

  const queryId = typeof req?.query?.id === "string" ? req.query.id.trim() : "";
  return isValidPlaceId(queryId) ? queryId : "";
}

/**
 * Selects the best OpenGraph preview image for WhatsApp rich cards,
 * prioritizing the Entrance / Ramp photo so companions immediately see it.
 */
function pickPreviewImage(place) {
  const photosArray = Array.isArray(place?.photos) ? place.photos : [];
  const candidates = [
    place?.entrance_photo_url,
    place?.photo_url,
    ...photosArray,
    place?.elevator_photo_url,
    place?.restroom_photo_url,
  ];
  for (const candidate of candidates) {
    const clean = sanitizeHttpUrl(candidate);
    if (clean) return clean;
  }
  return DEFAULT_OG_IMAGE;
}

function extractCoordinates(location) {
  if (!location || typeof location !== "object") return null;
  const lat = Number(location.latitude ?? location._latitude);
  const lng = Number(location.longitude ?? location._longitude);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
  return { lat, lng };
}

function buildAccessibilityRows(place) {
  const f = place?.accessibility_features && typeof place.accessibility_features === "object"
    ? place.accessibility_features
    : {};
  const specs = [
    { key: "wheelchairEntrance", label: "مدخل مناسب للكرسي المتحرك" },
    { key: "ramp", label: "منحدر (رامب)" },
    { key: "suitableElevator", label: "مصعد مجهز ومناسب" },
    { key: "accessibleRestroom", label: "حمام مخصص لذوي الإعاقة" },
    { key: "accessibleParking", label: "موقف سيارات مخصص" },
  ];
  return specs.map((spec) => {
    const known = typeof f[spec.key] === "boolean";
    return {
      label: spec.label,
      known,
      value: known ? f[spec.key] : false,
    };
  });
}

function buildOgDescription(place, rows) {
  const available = rows.filter((r) => r.known && r.value).map((r) => r.label);
  const isFieldVerified =
    place?.verification_status === "verified" &&
    typeof place?.verification_evidence === "string" &&
    place.verification_evidence.trim().length > 0;
  const parts = [];
  if (isFieldVerified) parts.push("موثّق ميدانياً");
  if (available.length > 0) parts.push(available.join(" • "));
  if (place?.city || place?.governorate) {
    parts.push([place.city, place.governorate].filter(Boolean).join("، "));
  }
  if (place?.entrance_photo_url) {
    parts.push("شاهد صور المدخل والمنحدر");
  }
  return parts.length > 0
    ? parts.join(" — ")
    : "تفاصيل الإتاحة وصور المدخل والمنحدر على دليل ONEWAY — اعرف المكان قبل ما تروح.";
}

function renderPlaceShareHtml({ placeId, place }) {
  const encodedId = encodeURIComponent(placeId);
  const canonicalUrl = `${SITE_ORIGIN}/place/${encodedId}`;
  const customSchemeUrl = `onewayegypt://onewayegypt.org/place/${encodedId}`;
  const androidIntentUrl =
    `intent://onewayegypt.org/place/${encodedId}` +
    `#Intent;scheme=https;package=${ANDROID_PACKAGE};` +
    `S.browser_fallback_url=${encodeURIComponent(PLAY_STORE_URL)};end`;

  const name = (typeof place?.name === "string" && place.name.trim()) || "مكان على ONEWAY";
  const category = typeof place?.category === "string" ? place.category.trim() : "";
  const city = typeof place?.city === "string" ? place.city.trim() : "";
  const governorate = typeof place?.governorate === "string" ? place.governorate.trim() : "";
  const address = typeof place?.address === "string" ? place.address.trim() : "";
  const description = typeof place?.description === "string" ? place.description.trim() : "";
  const openingHours = typeof place?.opening_hours === "string" ? place.opening_hours.trim() : "";
  const phone = typeof place?.phone_number === "string" ? place.phone_number.trim() : "";
  const isFieldVerified =
    place?.verification_status === "verified" &&
    typeof place?.verification_evidence === "string" &&
    place.verification_evidence.trim().length > 0;

  const featuresObj = place?.accessibility_features || {};
  const corridorWidth =
    typeof featuresObj.corridorWidth === "string" ? featuresObj.corridorWidth.trim() : "";
  const entranceObstacles =
    typeof featuresObj.entranceObstacles === "string" ? featuresObj.entranceObstacles.trim() : "";

  const rows = buildAccessibilityRows(place);
  const ogTitle = `${name} — تفاصيل الإتاحة على ONEWAY`;
  const ogDescription = buildOgDescription(place, rows);
  const ogImage = pickPreviewImage(place);
  const coords = extractCoordinates(place?.location);
  const mapsUrl = coords
    ? `https://www.google.com/maps/dir/?api=1&destination=${coords.lat},${coords.lng}&travelmode=walking`
    : "";

  // Build photo gallery with Entrance / Ramp photo strictly FIRST.
  const photoCards = [];
  const seenUrls = new Set();
  const pushPhoto = (url, label, badge) => {
    const clean = sanitizeHttpUrl(url);
    if (!clean || seenUrls.has(clean)) return;
    seenUrls.add(clean);
    photoCards.push({ url: clean, label, badge });
  };
  pushPhoto(place?.entrance_photo_url, "صورة المدخل والمنحدر", "المدخل / المنحدر");
  pushPhoto(place?.elevator_photo_url, "صورة المصعد", "المصعد");
  pushPhoto(place?.restroom_photo_url, "صورة دورة المياه المهيأة", "حمام مجهز");
  pushPhoto(place?.photo_url, "صورة المكان", "الواجهة");
  if (Array.isArray(place?.photos)) {
    for (const extra of place.photos.slice(0, 3)) {
      pushPhoto(extra, "صورة إضافية للمكان", "صورة");
    }
  }

  const whatsAppReshareText = [
    `♿ تفاصيل الإتاحة في «${name}»`,
    category || city ? `📍 ${[category, city, governorate].filter(Boolean).join(" • ")}` : "",
    "📸 شوف صور المدخل والمنحدر وتفاصيل الإتاحة مباشرة:",
    canonicalUrl,
    "— عبر تطبيق ONEWAY (اعرف المكان قبل ما تروح)",
  ]
    .filter(Boolean)
    .join("\n");
  const whatsAppShareUrl = `https://wa.me/?text=${encodeURIComponent(whatsAppReshareText)}`;

  const photosHtml =
    photoCards.length > 0
      ? `<section class="card" aria-labelledby="photos-heading">
          <h2 id="photos-heading" class="section-title">📸 صور المدخل والمنحدر والإتاحة</h2>
          <div class="photo-grid">
            ${photoCards
              .map(
                (p, idx) => `<a class="photo-card${idx === 0 ? " is-featured" : ""}" href="${escapeHtml(p.url)}" target="_blank" rel="noopener noreferrer">
                  <img src="${escapeHtml(p.url)}" alt="${escapeHtml(`${p.label} — ${name}`)}" loading="${idx === 0 ? "eager" : "lazy"}" />
                  <span class="photo-badge">${escapeHtml(p.badge)}</span>
                </a>`,
              )
              .join("")}
          </div>
        </section>`
      : "";

  const featuresHtml = rows
    .map((r) => {
      const cls = !r.known ? "is-unknown" : r.value ? "is-yes" : "is-no";
      const icon = !r.known ? "؟" : r.value ? "✓" : "✕";
      const statusText = !r.known ? "غير محدد" : r.value ? "متاح" : "غير متاح";
      return `<li class="feature-row ${cls}">
        <span class="feature-icon" aria-hidden="true">${icon}</span>
        <span class="feature-name">${escapeHtml(r.label)}</span>
        <span class="feature-val">${statusText}</span>
      </li>`;
    })
    .join("");

  const metaPills = [
    category ? `<span class="pill pill-cat">${escapeHtml(category)}</span>` : "",
    isFieldVerified
      ? `<span class="pill pill-verified">✓ تم التحقق ميدانياً</span>`
      : `<span class="pill pill-pending">مسجّل — بانتظار فحص ميداني</span>`,
    city || governorate
      ? `<span class="pill pill-loc">📍 ${escapeHtml([city, governorate].filter(Boolean).join(" - "))}</span>`
      : "",
  ]
    .filter(Boolean)
    .join("");

  return `<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>${escapeHtml(ogTitle)}</title>
  <meta name="description" content="${escapeHtml(ogDescription)}" />
  <meta name="theme-color" content="#061320" />
  <link rel="canonical" href="${escapeHtml(canonicalUrl)}" />
  <meta property="og:type" content="website" />
  <meta property="og:site_name" content="ONEWAY — مصر بدون عوائق" />
  <meta property="og:locale" content="ar_EG" />
  <meta property="og:url" content="${escapeHtml(canonicalUrl)}" />
  <meta property="og:title" content="${escapeHtml(ogTitle)}" />
  <meta property="og:description" content="${escapeHtml(ogDescription)}" />
  <meta property="og:image" content="${escapeHtml(ogImage)}" />
  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:title" content="${escapeHtml(ogTitle)}" />
  <meta name="twitter:description" content="${escapeHtml(ogDescription)}" />
  <meta name="twitter:image" content="${escapeHtml(ogImage)}" />
  <link rel="icon" type="image/png" href="${SITE_ORIGIN}/img/icon-64.png" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Cairo:wght@400;600;700;800&display=swap" rel="stylesheet" />
  <style>
    :root { --bg: #061320; --surface: #0f2438; --card: #122b42; --border: rgba(255,255,255,0.12); --teal: #1a9e96; --wa: #0e7a46; --text: #f8fafc; --muted: #b6c7d9; --ok: #22c55e; --warn: #f59e0b; --no: #f87171; }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: 'Cairo', system-ui, -apple-system, sans-serif; background: var(--bg); color: var(--text); line-height: 1.6; }
    a { color: inherit; text-decoration: none; }
    .topbar { background: rgba(6,19,32,0.92); border-bottom: 1px solid var(--border); padding: 12px 16px; position: sticky; top: 0; z-index: 10; backdrop-filter: blur(8px); }
    .topbar-inner { max-width: 720px; margin: 0 auto; display: flex; align-items: center; justify-content: space-between; gap: 12px; }
    .brand { display: flex; align-items: center; gap: 10px; font-weight: 800; font-size: 1.15rem; }
    .brand img { width: 34px; height: 34px; border-radius: 50%; }
    .brand b { color: var(--teal); }
    .wrap { max-width: 720px; margin: 0 auto; padding: 18px 16px 48px; display: flex; flex-direction: column; gap: 16px; }
    .card { background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 18px; }
    h1 { margin: 0 0 10px; font-size: 1.55rem; line-height: 1.3; font-weight: 800; }
    .pills { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 12px; }
    .pill { font-size: 0.82rem; font-weight: 700; padding: 4px 11px; border-radius: 999px; background: rgba(255,255,255,0.08); }
    .pill-verified { background: rgba(34,197,94,0.18); color: #86efac; }
    .pill-pending { background: rgba(245,158,11,0.18); color: #fde68a; }
    .pill-cat { background: rgba(26,158,150,0.22); color: #7ef2e9; }
    .desc { margin: 0; color: var(--muted); font-size: 0.96rem; }
    .actions { display: grid; grid-template-columns: 1fr; gap: 10px; margin-top: 16px; }
    @media (min-width: 520px) { .actions-2 { grid-template-columns: 1fr 1fr; } }
    .btn { display: inline-flex; align-items: center; justify-content: center; gap: 8px; min-height: 48px; padding: 10px 16px; border-radius: 14px; font-weight: 800; font-size: 0.96rem; border: 1px solid transparent; text-align: center; }
    .btn-primary { background: var(--teal); color: #04131d; }
    .btn-wa { background: var(--wa); color: #ffffff; }
    .btn-outline { background: rgba(255,255,255,0.06); border-color: var(--border); color: var(--text); }
    .section-title { margin: 0 0 12px; font-size: 1.12rem; font-weight: 800; }
    .photo-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); gap: 10px; }
    .photo-card { position: relative; border-radius: 14px; overflow: hidden; border: 1px solid var(--border); background: var(--surface); aspect-ratio: 4/3; display: block; }
    .photo-card.is-featured { grid-column: 1 / -1; aspect-ratio: 16/9; border-color: var(--teal); }
    .photo-card img { width: 100%; height: 100%; object-fit: cover; display: block; }
    .photo-badge { position: absolute; bottom: 8px; right: 8px; background: rgba(6,19,32,0.82); color: #fff; font-size: 0.78rem; font-weight: 700; padding: 3px 10px; border-radius: 999px; }
    .feature-list { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: 8px; }
    .feature-row { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 12px; background: rgba(255,255,255,0.04); }
    .feature-icon { width: 26px; height: 26px; border-radius: 50%; display: inline-flex; align-items: center; justify-content: center; font-weight: 800; flex-shrink: 0; }
    .is-yes .feature-icon { background: rgba(34,197,94,0.2); color: var(--ok); }
    .is-no .feature-icon { background: rgba(248,113,113,0.2); color: var(--no); }
    .is-unknown .feature-icon { background: rgba(245,158,11,0.2); color: var(--warn); }
    .feature-name { flex: 1; font-weight: 600; }
    .feature-val { font-size: 0.85rem; color: var(--muted); font-weight: 700; }
    .note-box { margin-top: 10px; padding: 10px 12px; border-radius: 12px; background: rgba(245,158,11,0.12); border: 1px solid rgba(245,158,11,0.3); color: #fde68a; font-size: 0.9rem; }
    .info-line { display: flex; justify-content: space-between; gap: 12px; padding: 8px 0; border-bottom: 1px solid var(--border); font-size: 0.92rem; }
    .info-line:last-child { border-bottom: 0; }
    .info-k { color: var(--muted); }
    footer { text-align: center; color: var(--muted); font-size: 0.84rem; padding-top: 8px; }
  </style>
</head>
<body>
  <header class="topbar">
    <div class="topbar-inner">
      <a class="brand" href="${SITE_ORIGIN}/">
        <img src="${SITE_ORIGIN}/img/icon-192.png" alt="ONEWAY" />
        <span>ONE<b>WAY</b></span>
      </a>
      <a class="btn btn-primary" style="min-height:38px;padding:6px 14px;font-size:0.84rem;" id="open-app-top" href="${escapeHtml(customSchemeUrl)}">افتح التطبيق</a>
    </div>
  </header>

  <main class="wrap">
    <section class="card">
      <h1>${escapeHtml(name)}</h1>
      <div class="pills">${metaPills}</div>
      ${description ? `<p class="desc">${escapeHtml(description)}</p>` : ""}
      <div class="actions">
        <a class="btn btn-primary" id="open-app-main" href="${escapeHtml(customSchemeUrl)}">📱 افتح بطاقة المكان في تطبيق ONEWAY</a>
      </div>
      <div class="actions actions-2">
        ${mapsUrl ? `<a class="btn btn-outline" href="${escapeHtml(mapsUrl)}" target="_blank" rel="noopener noreferrer">🗺️ الاتجاهات على الخريطة</a>` : ""}
        <a class="btn btn-wa" href="${escapeHtml(whatsAppShareUrl)}" target="_blank" rel="noopener noreferrer">💬 ابعت تفاصيل الإتاحة لصاحبك/مرافقك</a>
      </div>
    </section>

    ${photosHtml}

    <section class="card" aria-labelledby="a11y-heading">
      <h2 id="a11y-heading" class="section-title">♿ تفاصيل الإتاحة</h2>
      <ul class="feature-list">${featuresHtml}</ul>
      ${corridorWidth ? `<div class="note-box" style="background:rgba(26,158,150,0.14);border-color:rgba(26,158,150,0.35);color:#ccfbf1;">📏 <strong>عرض الممرات:</strong> ${escapeHtml(corridorWidth)}</div>` : ""}
      ${entranceObstacles ? `<div class="note-box">⚠️ <strong>ملاحظة عن المدخل:</strong> ${escapeHtml(entranceObstacles)}</div>` : ""}
    </section>

    ${
      address || openingHours || phone
        ? `<section class="card" aria-labelledby="info-heading">
            <h2 id="info-heading" class="section-title">📌 العنوان والتواصل</h2>
            ${address ? `<div class="info-line"><span class="info-k">العنوان</span><span>${escapeHtml(address)}</span></div>` : ""}
            ${openingHours ? `<div class="info-line"><span class="info-k">مواعيد العمل</span><span>${escapeHtml(openingHours)}</span></div>` : ""}
            ${phone ? `<div class="info-line"><span class="info-k">الهاتف</span><a href="tel:${escapeHtml(phone.replace(/\s+/g, ""))}">${escapeHtml(phone)}</a></div>` : ""}
          </section>`
        : ""
    }

    <footer>
      ONEWAY — اعرف المكان قبل ما تروح • دليل الأماكن المهيأة في مصر
      <br />
      <a href="${SITE_ORIGIN}/" style="color:#7ef2e9;text-decoration:underline;">تعرّف على تطبيق ONEWAY</a>
    </footer>
  </main>

  <script>
    (function () {
      var isAndroid = /Android/i.test(navigator.userAgent || "");
      if (isAndroid) {
        var intentHref = ${JSON.stringify(androidIntentUrl)};
        var topBtn = document.getElementById("open-app-top");
        var mainBtn = document.getElementById("open-app-main");
        if (topBtn) topBtn.setAttribute("href", intentHref);
        if (mainBtn) mainBtn.setAttribute("href", intentHref);
      }
    })();
  </script>
</body>
</html>`;
}

function renderNotFoundHtml() {
  return `<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>ONEWAY — اعرف المكان قبل ما تروح</title>
  <meta property="og:title" content="ONEWAY — دليل الأماكن المهيأة في مصر" />
  <meta property="og:description" content="اعرف تفاصيل الإتاحة وصور المدخل والمنحدر قبل ما تروح عبر تطبيق ONEWAY." />
  <meta property="og:image" content="${DEFAULT_OG_IMAGE}" />
  <meta name="theme-color" content="#061320" />
  <style>
    body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #061320; color: #f8fafc; font-family: system-ui, sans-serif; padding: 24px; text-align: center; }
    .box { max-width: 440px; background: #122b42; border: 1px solid rgba(255,255,255,0.12); border-radius: 18px; padding: 28px 22px; }
    a { display: inline-block; margin-top: 16px; background: #1a9e96; color: #04131d; font-weight: 800; padding: 12px 22px; border-radius: 12px; text-decoration: none; }
  </style>
</head>
<body>
  <div class="box">
    <h1>لم نجد بطاقة هذا المكان</h1>
    <p>قد يكون الرابط غير مكتمل أو أن المكان لم يُنشر بعد على ONEWAY.</p>
    <a href="${SITE_ORIGIN}/">استكشف ONEWAY</a>
  </div>
</body>
</html>`;
}

module.exports = {
  SITE_ORIGIN,
  DEFAULT_OG_IMAGE,
  ANDROID_PACKAGE,
  PLAY_STORE_URL,
  escapeHtml,
  sanitizeHttpUrl,
  isValidPlaceId,
  extractPlaceIdFromRequest,
  pickPreviewImage,
  extractCoordinates,
  buildAccessibilityRows,
  buildOgDescription,
  renderPlaceShareHtml,
  renderNotFoundHtml,
};
