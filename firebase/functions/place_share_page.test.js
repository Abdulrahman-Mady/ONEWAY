const test = require("node:test");
const assert = require("node:assert/strict");

const {
  DEFAULT_OG_IMAGE,
  extractPlaceIdFromRequest,
  pickPreviewImage,
  renderPlaceShareHtml,
  renderNotFoundHtml,
} = require("./place_share_page");

test("extractPlaceIdFromRequest parses /place/:id and /place-details?id= safely", () => {
  assert.equal(
    extractPlaceIdFromRequest({ path: "/place/nmec_cairo", query: {} }),
    "nmec_cairo",
  );
  assert.equal(
    extractPlaceIdFromRequest({ path: "/place/nmec_cairo/", query: {} }),
    "nmec_cairo",
  );
  assert.equal(
    extractPlaceIdFromRequest({ path: "/place-details", query: { id: "cairo_mall_1" } }),
    "cairo_mall_1",
  );
  // Reject path traversal & malformed IDs
  assert.equal(extractPlaceIdFromRequest({ path: "/place/..", query: {} }), "");
  assert.equal(extractPlaceIdFromRequest({ path: "/place/a/b", query: {} }), "");
  assert.equal(extractPlaceIdFromRequest({ path: "/place/", query: {} }), "");
});

test("pickPreviewImage prioritizes entrance_photo_url over generic photo_url and rejects unsafe schemes", () => {
  const withEntrance = {
    entrance_photo_url: "https://cdn.onewayegypt.org/entrance.jpg",
    photo_url: "https://cdn.onewayegypt.org/main.jpg",
  };
  assert.equal(pickPreviewImage(withEntrance), "https://cdn.onewayegypt.org/entrance.jpg");

  const withUnsafeEntrance = {
    entrance_photo_url: "javascript:alert(1)",
    photo_url: "https://cdn.onewayegypt.org/main.jpg",
  };
  assert.equal(pickPreviewImage(withUnsafeEntrance), "https://cdn.onewayegypt.org/main.jpg");

  assert.equal(pickPreviewImage({}), DEFAULT_OG_IMAGE);
});

test("renderPlaceShareHtml emits WhatsApp OG tags, entrance/ramp gallery, Android intent link, and escapes XSS", () => {
  const html = renderPlaceShareHtml({
    placeId: "nmec_cairo",
    place: {
      name: 'المتحف <script>alert("xss")</script>',
      category: "سياحة وثقافة",
      city: "الفسطاط",
      governorate: "القاهرة",
      address: "عين الصيرة",
      verification_status: "verified",
      verification_evidence: "فحص ميداني موثق",
      entrance_photo_url: "https://cdn.onewayegypt.org/entrance_ramp.jpg",
      elevator_photo_url: "https://cdn.onewayegypt.org/elevator.jpg",
      photo_url: "https://cdn.onewayegypt.org/front.jpg",
      location: { latitude: 30.0082, longitude: 31.2484 },
      accessibility_features: {
        wheelchairEntrance: true,
        ramp: true,
        suitableElevator: true,
        accessibleRestroom: false,
        corridorWidth: "150 سم",
        entranceObstacles: "بدون درجات",
      },
    },
  });

  // OG tags prioritize entrance/ramp photo
  assert.ok(html.includes('property="og:image" content="https://cdn.onewayegypt.org/entrance_ramp.jpg"'));
  assert.ok(html.includes('property="og:url" content="https://onewayegypt.org/place/nmec_cairo"'));
  // Android App Link intent & custom scheme
  assert.ok(html.includes("intent://onewayegypt.org/place/nmec_cairo"));
  assert.ok(html.includes("package=com.onewayegypt.app"));
  assert.ok(html.includes("onewayegypt://onewayegypt.org/place/nmec_cairo"));
  // Companion WhatsApp re-share CTA
  assert.ok(html.includes("ابعت تفاصيل الإتاحة لصاحبك/مرافقك"));
  assert.ok(html.includes("https://wa.me/?text="));
  // Strict XSS escaping
  assert.ok(!html.includes('<script>alert("xss")</script>'));
  assert.ok(html.includes("&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;"));
});

test("renderNotFoundHtml renders friendly Arabic fallback", () => {
  const html = renderNotFoundHtml();
  assert.ok(html.includes("لم نجد بطاقة هذا المكان"));
  assert.ok(html.includes("https://onewayegypt.org/"));
});
