# دليل نشر تطبيق ONEWAY على Google Play

## 1. معرّف التطبيق (Package ID) وربطه بـ Firebase
تم اعتماد معرّف التطبيق الرسمي **`com.onewayegypt.app`** وربطه بالفعل داخل `android/app/google-services.json` (مشروع `oneway-f665d`).
> **مهم جداً لعمل Google Sign-In في نسخة المتجر:**
1. بعد إنشاء مفتاح الرفع (`upload-keystore.jks`) وتفعيل **Play App Signing** في Google Play Console، أضف بصمات `SHA-1` و`SHA-256` لكلٍ من **Upload key** و**App signing key** داخل **Firebase Console → Project Settings → Your Apps (`com.onewayegypt.app`)**.
2. حمّل ملف `google-services.json` المحدّث واستبدله بـ `android/app/google-services.json` قبل بناء النسخة النهائية.

---

## 2. إنشاء مفتاح التوقيع (Upload Keystore)
نفّذ الأمر التالي مرة واحدة واحفظ الملف وكلمات المرور في مكان آمن جداً (لا ترفعه على Git أبداً):

```powershell
keytool -genkey -v -keystore android/upload-keystore.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

ثم انسخ `android/key.properties.template` إلى `android/key.properties` وضع فيه كلمات المرور:

```properties
storePassword=كلمة_مرور_المخزن
keyPassword=كلمة_مرور_المفتاح
keyAlias=upload
storeFile=../upload-keystore.jks
```

---

## 3. تسجيل بصمات SHA-1 و SHA-256 في Firebase (ضروري لـ Google Sign-In)
استخرج البصمات من مفتاح الـ release:
```powershell
keytool -list -v -keystore android/upload-keystore.jks -alias upload
```
أضف بصمات `SHA-1` و `SHA-256` في **Firebase Console → Project Settings → Your Apps (Android)** ثم حمّل `google-services.json` المحدّث.
> **ملاحظة:** بعد تفعيل Google Play App Signing على Play Console، انسخ أيضاً `SHA-1` و `SHA-256` الخاصة بـ **App signing key certificate** من Play Console وأضفها في Firebase Console.

---

## 4. بناء ملف النشر (.aab)
```powershell
flutter clean
flutter pub get
flutter test
flutter build appbundle --release
```
الملف الناتج سيكون في:
`build/app/outputs/bundle/release/app-release.aab`

---

## 5. متطلبات Google Play Console (نموذج Data Safety والسياسات)
- **سياسة الخصوصية (Privacy Policy URL):** محتوى السياسة جاهز داخل التطبيق (`الإعدادات ← سياسة الخصوصية`) — انشر نفس النص على صفحة ويب (مثلاً GitHub Pages أو Firebase Hosting) وضع رابطها في Play Console.
- **حذف الحساب والبيانات (Account Deletion):** متوفر داخل التطبيق (`الإعدادات ← حذف الحساب والبيانات نهائياً`) — ضع رابط سياسة الخصوصية أو صفحة طلب الحذف في خانة Data Deletion بـ Play Console.
- **البيانات المُجمّعة في Data Safety:**
  - Personal info: Name, Email address, Phone number (optional) — App functionality, Account management.
  - Location: Approximate / Precise location (optional, in-use only for nearby places & SOS).
  - Photos: User-uploaded barrier photos (optional).
  - Audio: Voice search via microphone (processed on-device / not stored).
- **الإفصاحات (Declarations):**
  - التطبيق ليس تطبيقاً حكومياً (أرقام الطوارئ 123/122/180 مجرد اختصار اتصال).
  - أضف حساب اختبار (Test Account) في قسم **App Access** في Play Console ليتمكن مراجع Google من تجربة جميع الشاشات بسهولة.

---

## 6. ⚠️ درس مهم: لماذا كان التطبيق يقف على شاشة الشعار من Google Play (نوفمبر 2026)
نسخة الـ Release (المضغوطة بـ R8) كانت تفشل قبل ظهور أول شاشة لسببين متتاليين:
1. **R8 حذف مُنشئات (constructors) مكوّنات Firebase** (`CrashlyticsRegistrar` و `FirebaseCommonRegistrar`) فكان `Firebase.initializeApp()` يرمي خطأ، ولم يكن `runApp()` يُستدعى أبداً. الحل موجود في `android/app/proguard-rules.pro`.
2. **إضافة Crashlytics Gradle plugin كانت ناقصة** فكان التطبيق ينهار بعبارة `The Crashlytics build ID is missing`. الحل: `id "com.google.firebase.crashlytics"` في `android/app/build.gradle`.

> نسخة الـ Debug لا تُظهر أياً من المشكلتين، لذلك **اختبر دائماً ملف الـ AAB نفسه قبل رفعه** (الخطوة 7).

## 7. اختبار ملف الـ AAB كما يثبّته Google Play (قبل كل رفع)
```powershell
flutter build appbundle --release
java -jar bundletool.jar build-apks --bundle=build/app/outputs/bundle/release/app-release.aab --output=app.apks --connected-device
java -jar bundletool.jar install-apks --apks=app.apks
adb logcat | Select-String "flutter|AndroidRuntime|FATAL"
```
(`bundletool` من https://github.com/google/bundletool/releases)

## 8. بصمات التوقيع المطلوب تسجيلها في Firebase (`com.onewayegypt.app`)
| المفتاح | SHA-1 | مُسجّل؟ |
|---|---|---|
| Debug | `99:94:83:30:F7:04:E7:46:C3:CE:77:A6:1B:48:D0:E0:E4:D5:D4:AA` | ✅ |
| Upload key (`upload-keystore.jks`) | `CE:7D:B1:E3:5C:04:4B:15:01:30:58:AE:AB:83:8C:5B:11:C8:2A:D8` | ✅ |
| App signing key (المفتاح الذي يوقّع به Google Play النسخة المنزّلة من المتجر) | `8F:71:80:E8:87:BA:21:0B:01:6D:A5:AB:D2:10:C0:F5:57:9E:4B:0C` | ✅ (سُجّل في 1 ديسمبر 2026) |

بدون مفتاح **App signing** لن يعمل تسجيل الدخول بـ Google ولا App Check (Play Integrity) في النسخة المنزّلة من المتجر.
> **درس (ديسمبر 2026):** كانت بصمة SHA-256 لمفتاح App signing مسجّلة لكن SHA-1 لا، فرفض Google الدخول بخطأ `UNREGISTERED_ON_API_CONSOLE` / `Account reauth failed`. تسجيل الدخول بـ Google يعتمد على **SHA-1**. للتأكد من البصمة الفعلية لنسخة المتجر: اسحب الـ APK من الهاتف (`adb shell pm path com.onewayegypt.app` ثم `adb pull`) وشغّل `apksigner verify --print-certs base.apk`، ثم قارنها بـ `firebase apps:android:sha:list <appId>`.
أضف أيضاً **SHA-256** للمفتاحين في: Firebase Console ← App Check ← تطبيق Android ← Play Integrity.

## 9. رقم الإصدار
ارفع `version:` في `pubspec.yaml` قبل كل رفع (مثال: `1.0.1+4` ثم `1.0.2+5`)؛ Google Play يرفض أي `versionCode` مستخدم سابقاً.

## 10. صور بطاقة المتجر (Store listing graphics)
- كل الصور في `docs/play-store/`: رمز 512×512، رسم مميز 1024×500، و4 لقطات هاتف 1080×2160.
- Google Play لا يقبل نسبة أطول من 2:1، ولقطة المحاكي 1080×2400 (2.22:1)؛ لذلك توضع كل لقطة داخل إطار 1080×2160 مع عنوان عربي.
- طريقة الإنشاء: صفحة HTML تُصوَّر بـ Edge headless (يدعم تشكيل الحروف العربية وخط Cairo):
  `msedge --headless=new --force-device-scale-factor=1 --window-size=1080,2160 --screenshot=out.png page.html`
- إفصاح الذكاء الاصطناعي في Play: الرسم المميز ولقطة الشاشة الرئيسية مُعلَّمتان "مُنشأة/مُعدّلة بالذكاء الاصطناعي" لأنهما تحتويان رسم `home_skyline_band.jpg`؛ الرمز يُرسم برمجياً (`tool/generate_app_icon.py`).
