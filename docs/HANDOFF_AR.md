# تسليم مشروع 3Eplan: كل ما يلزم لإكمال العمل من أي جهاز أو أي نموذج

آخر تحديث: 12 ديسمبر 2026، بعد تسليم الإصدار **0.27.0 (build 29)**.

هذا الملف موجّه لأي مطوّر أو نموذج ذكاء اصطناعي (Claude Code أو Codex أو غيرهما) يكمل العمل من جهاز آخر. اقرأه كاملًا قبل أي تعديل، ثم [`docs/ROADMAP_AR.md`](ROADMAP_AR.md) و[`README.md`](../README.md).

> المستودع `3EGY/3Eplan` **عام (Public)**. لا تضع فيه كلمات سر أو مفاتيح أو بيانات شخصية لصاحب المشروع (البريد أو الهاتف أو غيرها).

---

## 0. الخلاصة في دقيقة

| البند | القيمة |
|---|---|
| المشروع | تطبيق آيفون يمسح الغرف بحساس LiDAR ويخرج مخططًا ونموذجًا ثلاثي الأبعاد، وعليه عناصر التخصصات (كهرباء، سباكة، دهانات، نجارة، فرش)، والتمديدات والأسلاك، والإضاءة الواقعية، والحصر والتصدير. ومعه **موقع ويب** فيه كل شيء ما عدا المسح بالكاميرا |
| المستودع | `https://github.com/3EGY/3Eplan` |
| فرع العمل الحالي | **`phase-3/web`** (فيه كل العمل من 0.10 حتى 0.27، ولم يُدمج في `main`) |
| `main` | متوقف عند 0.9.0 (دُمج بطلب صاحب المشروع في PR رقم 1). **لا يُدمج فيه شيء إلا بموافقته الصريحة** |
| آخر نسخة آيفون | 0.27.0 build 29. **النسخة القادمة: 0.28.0 build 30** |
| الموقع المنشور | https://3egy.github.io/3Eplan/ (يُنشر تلقائيًا من `phase-3/web`) |
| معرّف التطبيق | `com.essam.3E.plan`، والاسم الظاهر 3Eplan، والهدف والـ scheme `ThreeEPlan`، ونظام iOS 18 فأحدث |
| اللغات | عربي وإنجليزي فقط. مفاتيح الكود بالإنجليزية |
| البناء | **لا يوجد Mac ولا Xcode ولا Swift على جهاز التطوير (Windows).** كل بناء واختبار Swift يتم على GitHub Actions |
| التثبيت على الآيفون | صاحب المشروع يثبّت ملف IPA غير موقّع بـ **Sideloadly** ويجرب بنفسه |
| ما ينتظرنا الآن | لا يوجد عمل مفتوح. ننتظر نتيجة تجربة صاحب المشروع على الجهاز لملف العرض التفاعلي وطلبه التالي (القسم 4) |

---

## 1. طريقة التعامل مع صاحب المشروع (متفق عليها)

1. **كل الردود بالعربية**: رسائل الحالة والملخصات والأسئلة. الكود وأسماء الملفات والتعليقات ورسائل الـ commit بالإنجليزية.
2. **كل نسخة تجريبية لازم فيها شيء يُرى في التطبيق.** لو خطوة داخلية لا تظهر، قل ذلك بوضوح قبل البدء. (اشتكى من نسخة تأسيس بلا أي تغيير ظاهر: «لا يوجد اي جديد».)
3. **كل ميزة تُعمل على الويب والآيفون معًا**، إلا لو طلب غير ذلك. القواعد والهندسة والحصر والتصدير تُكتب في `ThreeEPlan/Core` المشتركة.
4. **لا دمج في `main` إلا بموافقته.** والعمل يكون على `phase-3/web` أو فرع `phase-*` جديد منه.
5. عند التسليم: ملف IPA مع رقم النسخة، وصور الشاشات من المحاكي، وشرح قصير بالعربية لما تغيّر، **وما لم يُجرَّب** (مثل: «لم يُجرَّب على جهاز حقيقي»).
6. اذكر بصراحة ما لم يتم وما لم يُتحقق منه. لا تدّعِ أن شيئًا يعمل على الجهاز وأنت لم تره.
7. صاحب المشروع يعطي الطلبات بالعربية العامية المصرية، وأحيانًا يترك الاختيار للمطوّر («شوف بخبرتك… نفذه دون التأثير على ما وصلنا إليه»). عندها اختر الأنسب ونفّذه، ولا توقف العمل بأسئلة غير ضرورية.
8. يوجد في جذر المستودع ملفان عربيان من صاحب المشروع (`خطة-المشروع-الموحد-3Eplan.md` و`دراسة-تطبيق-المسح-والحصر.md`). أُضيفا بالخطأ في commit قديم. **اتركهما كما هما ولا تسأل عنهما.**

---

## 2. القرارات المعتمدة

- **مشروع واحد فقط** هو `3EGY/3Eplan`: الهيكل من 3Eplan الأصلي (مسح غرف متعددة بـ RoomPlan و`StructureBuilder`)، والميزات منقولة من تطبيق 3EQTO (النسختين). توقف تطوير 3EQTO، ويبقى مثبتًا للمقارنة.
- الكود الأصلي من مشروع [Shellplan](https://github.com/srmming/Shellplan) بترخيص MIT. ملف `LICENSE` يبقى.
- **نواة Swift واحدة مشتركة** (`ThreeEPlan/Core`):
  - تُبنى داخل تطبيق الآيفون مباشرة.
  - وتُبنى إلى **WebAssembly** للموقع (`web/core`)، وسيستخدمها لاحقًا تطبيق أندرويد.
  - **واجهة ويب واحدة** (`web/site`) للموقع، وستُغلَّف لاحقًا كتطبيق أندرويد.
  - الآيفون واجهته SwiftUI/SceneKit أصلية على نفس النواة.
- على الويب يبقى خيار المسح، ويظهر عند الضغط عليه: «قم بتوصيل الهاتف أو جهاز المسح» (بنص صاحب المشروع). الربط الفعلي بالهاتف أو جهاز المسح لاحقًا.
- ملف المشروع الكامل امتداده `.3EQTO` (ملف ZIP فيه `manifest.json` و`project.json` والصور والمسح الأصلي والخريطة المكانية). به ينتقل المشروع بين الآيفون والويب.
- الإحداثيات: يد يمنى، **Z لأعلى**، الوحدة متر، والأرضية عند z = 0.
- مجلد التطبيق في «الملفات» على الآيفون اسمه 3Eplan، وفيه `Projects/<المشروع>/` و`Exports/<المشروع>/` و`Drawings/<الاسم>/` و`Unfinished Scans/` و`IES Library/`.
- على الويب تُحفظ المشاريع **داخل المتصفح نفسه** (IndexedDB)، وليس على خادم. لنقلها لجهاز آخر صدّرها كملف `.3EQTO`.

---

## 3. ما تم حتى الآن

التفاصيل الكاملة للإصدارات من 0.5 إلى 0.20 مكتوبة في [`docs/ROADMAP_AR.md`](ROADMAP_AR.md) (فقرات «ما تم في الإصدار…»)، وملخصها في `README.md`. الإصدارات بعدها:

| الإصدار | ما تم | أهم الملفات |
|---|---|---|
| 0.21.0 (23) | شبابيك شفافة يُرى من خلالها مع مباني أو زجاج أو لا شيء فوقها وتحتها. سلالم (من المسح أو من خطوط المخطط أو يدويًا). طبقات المسح الحقيقية، وبطاقة لكل عنصر. طبقات المخطط (عرض وحدها، إخفاء، نقل لطبقة أخرى، إعادة تسمية، حذف). نموذج ثلاثي الأبعاد يدور في الصفحة الرئيسية للويب | `Core/Geometry/Stairs*.swift`، `OpeningFill.swift`، `web/site/src/stairs.tsx`، `survey*.tsx` |
| 0.22.0 (24) | مباني فوق وتحت كل شباك مرسوم في المخطط. سلالم L وU وثلاث قلبات مع إعداداتها (القائمة 12–17 سم، الدرجات، القلبات، الدرج المروحي، البلاطة، الدرابزين، اللون). صور مصغرة للمخططات في الويب | `Core/Geometry/StairFinder.swift`، `StairBody.swift` |
| 0.23.0 (25) | **الإضاءة الواقعية**: اللمبة لا تضيء إلا لو خط ممدود يوصلها بمفتاح مغذّى. وقت اليوم. مكتبة ملفات IES/LDT. إعدادات كل لمبة. خريطة لوكس وتقرير لكل غرفة. وصور من المحاكي في البناء | `Core/Lighting/*` (`LightSpec`، `LightingCircuits`، `LightBaker`، `Photometry`، `DayLight`، `RayScene`، `LightMesh`)، `ThreeEPlan/Lighting/*`، `web/site/src/lighting.tsx` و`lamps.tsx` و`lightscene.ts` و`ies.tsx` |
| 0.24.0 (26) | **ربط المفاتيح باللمبات**: من المفتاح تختار لمبات كل زر (ثلاثة أزرار = ثلاث مجموعات…)، ومن اللمبة تختار المفتاح والزر الذي يشغّلها، أو «تلقائي»، أو «بدون مفتاح». ويُعاد مدّ خطوط اللمبات التلقائية لذلك المفتاح، ولا تُلمس الخطوط المرسومة يدويًا | `Core/Lighting/LampLinks.swift`، `RoutePlanner.relink`، `web/core/.../LightCalls.swift` (`links.*`)، `web/site/src/links.tsx`، `ThreeEPlan/Trades/Shared/LampLinkViews.swift` |
| 0.25.0 (27) | **ملف العرض التفاعلي**: في مركز التصدير (ويب وآيفون) صف «ملف عرض المشروع (HTML)». يصدّر ملف HTML واحد يفتح في أي متصفح بلا إنترنت، فيه المخطط 2D بطبقاته والمجسم 3D مضاءً. للعرض فقط: تشغيل وإطفاء المفاتيح (كل زر، والدمر)، إظهار الطبقات وإخفاؤها، وقت اليوم، السطوع، الأسقف، توهج اللمبات، أشعة الضوء، خريطة اللوكس، الوقوف داخل غرفة، حفظ صورة. الإضاءة محسوبة مسبقًا بالنواة لكل مصدر ولكل وقت شمس، والصفحة تجمعها فقط (نفس معادلة `LightBaker.colors`، ومختبرة على Linux). على الآيفون يُفتح الملف داخل التطبيق بعد التصدير ومعه زر مشاركة | `Core/Export/ProjectViewer.swift` (الحزمة E3V1 والصفحة)، `Core/Export/PlanSVG.swift`، `LightBaker.baked`/`bakedSun`، `web/core/.../ViewerCalls.swift` (`viewer.*`)، `web/site/src/viewer/*` (برنامج الصفحة)، `viewerExport.ts`، `stage3d.ts`، `vite.viewer.config.ts`، `ThreeEPlan/Views/ViewerPreview.swift` |
| 0.26.0 (28) | **آخر مشروع مضاء في الصفحة الرئيسية**: كارت «آخر مشروع» (ويب وآيفون) يعرض المجسم وهو يلف مضاءً: كل اللمبات شغالة (حتى لو التمديدات غير مكتملة)، الوقت الظهر (12:00)، وإضاءة البيئة 5%. الإضاءة تُحسب بنفس محرك شاشة الإضاءة بنقاط أقل، ويظهر المجسم أثناء الحساب. على الويب تُحفظ النتيجة في المتصفح حتى يتغير المشروع، وعلى الآيفون تُحفظ في الذاكرة طول ما التطبيق مفتوح. صورة المحاكي `home` في `lighting-pictures` | `web/site/src/litturn.ts`، `home.tsx` (`Latest`)، `ThreeEPlan/Lighting/LitTurntable.swift`، `ProjectListView.latestSection` |
| 0.27.0 (29) | **أيقونة جديدة** (آخر طلب) من رسمة صاحب المشروع: «3E» فوق مخطط بيت بباب، وشعاع مسح برتقالي، وخط مقاس، وأركان كادر المسح. للآيفون: عادية وغامقة وtinted (الأزرق ممدود للأركان لأن النظام يقص الأيقونة بنفسه). للويب: `icon.png` و`icon-maskable.png` (الرسمة أصغر داخل دائرة أندرويد) و`favicon.png` لتاب المتصفح (البيت والحروف فقط). كلها تخرج من الأصل بـ `python Design/make_icons.py` (يحتاج Pillow وNumPy) | `Design/AppIcon-3E-source.webp`، `Design/make_icons.py`، `AppIcon.appiconset`، `web/site/public/{icon,icon-maskable,favicon}.png`، `manifest.webmanifest`، `index.html` |

**لم يُجرَّب على جهاز حقيقي بعد:** تقريبًا كل شيء من 0.7 حتى 0.27 (إضافة الغرف، حفظ تقدم المسح، الويدجت، التبريد، المطابقة السريعة والشمال، التثبيت على الحوائط، التمديدات، الإضاءة، ربط اللمبات، تصدير ملف العرض وفتحه على الآيفون، آخر مشروع مضاء في الصفحة الرئيسية، الأيقونة الجديدة على الشاشة الرئيسية). المسح والكاميرا لا يمكن التحقق منهما إلا على الآيفون.

---

## 4. ما سنفعله بعد ذلك

### 4.1 الآن
- لا يوجد عمل مفتوح ولا فرع معلّق. الخطوة التالية تأتي من صاحب المشروع: ملاحظاته على 0.27.0 وطلبه الجديد.
- عند أي طلب: اسحب آخر تعديل (`git pull`) واعمل على `phase-3/web`، والنسخة القادمة **0.28.0 build 30**.
- ملف العرض: برنامج الصفحة (`web/site/src/viewer/main.tsx`) يُبنى بـ `npm run viewer` إلى `web/site/public/viewer.js`، ويُضمَّن كما هو في كل ملف مصدَّر. أي تعديل في شكل الحزمة E3V1 يجب أن يتغير في `ProjectViewer.swift` و`viewer/light.ts` واختبار Linux معًا. وفي اختبار Linux نسخة Swift من جمع الصفحة (`vwColors`) تتأكد أن النتيجة تطابق النواة.

### 4.2 خطط مستقبلية ذكرها صاحب المشروع «للعلم» (لا تبدأها إلا بطلب صريح)
1. **تطبيق أندرويد** مثل الآيفون بكل وظائفه، ويستخدم حساسات العمق في الهواتف التي فيها ذلك. الطريق المتفق عليه: نفس النواة (WebAssembly) ونفس واجهة الويب داخل غلاف أندرويد. `vite.config.ts` يبني بمسارات نسبية لهذا السبب.
2. بعده نسخة من تطبيق الأندرويد لنظارة **Meta Quest 3** (فيها حساس عمق).
3. أوضاع **AR وVR وXR في الموقع** لفتح الصفحة داخل النظارة.
4. **ربط الهاتف أو جهاز المسح بالموقع** بدل رسالة «قم بتوصيل الهاتف أو جهاز المسح».

### 4.3 أشياء مقترحة أو مؤجلة (اسأل قبل تنفيذها)
- **استيراد مشاريع 3EQTO القديمة** (`.3eroom`) ثم أرشفة مستودعي 3EQTO. هذه المرحلة 8 في خريطة الطريق، ولم تبدأ.
- المرحلة الثالثة من التبريد: وضع مسح «الأركان فقط». اقتُرح وتأجل.
- اختيار الغرفة يدويًا للكاميرا (الآن تُختار تلقائيًا من الحائط أو الأرضية التي تضغطها). عُرض كاقتراح.
- الويدجت لم يظهر عند صاحب المشروع بعد التثبيت بـ Sideloadly، والسبب غير معروف. في الإعدادات فحص يوضح هل وصل امتداد الويدجت والمجلد المشترك.
- فكرة غير منفذة: أن تشغّل المفاتيح المراوح أو التكييف أيضًا. الربط الحالي للمبات ومفاتيح الإضاءة فقط.
- قبل النشر على App Store: سياسة خصوصية خاصة بصاحب المشروع.
- فقرة «الحالة الحالية» في `README.md` متوقفة عند 0.20 وتحتاج تحديثًا.

### 4.4 مخاطر يجب التأكد منها على الجهاز
- تطابق إحداثيات الكاميرا مع المخطط بعد دمج الغرف (`StructureBuilder`).
- المعاينة الخفيفة في التبريد تشارك جلسة ARSession واحدة بين `RoomCaptureView` و`RoomCaptureSession` ثانية. هذا أخطر جزء.
- اتجاه البوصلة (`CompassReader`) يُفحص ذاتيًا بالجاذبية أثناء التشغيل، ولم يُجرَّب.
- إعادة التموضع على الخريطة المحفوظة عند إضافة غرف وفي الكاميرا.

---

## 5. خريطة الملفات

```
3Eplan/
├─ project.yml                  # مشروع Xcode يُولَّد منه بـ XcodeGen (الإصدار ورقم البناء هنا)
├─ ThreeEPlan/                  # تطبيق الآيفون
│  ├─ Core/                     # النواة المشتركة (بلا UIKit/ARKit/SwiftUI). تُختبر على Linux وتُبنى للويب
│  │  ├─ Model/                 # FloorPlanData، Catalog، PlacementEngine (القواعد)، TradeDesign، Takeoff، TradeSettings، Project، SampleData، CoolScan، SpatialAlign، AppText (tr)
│  │  ├─ Geometry/              # Geo، WallEdit، WallCleanup، PlanMerge، RoomEdit، Stairs/StairBody/StairFinder، OpeningFill، Whitebox
│  │  ├─ Routing/               # Wiring (الأسلاك)، RoutePlanner (مدّ الخطوط تلقائيًا و relink)، RouteDrawing
│  │  ├─ Symbols/               # TradeLook، SymbolPen، PlanSymbolLibrary (رموز أوتوكاد)، ItemShapes (أشكال 3D)
│  │  ├─ Lighting/              # LightSpec، LightingCircuits، LampLinks، LightBaker، Photometry (IES/LDT)، DayLight، RayScene، LightMesh
│  │  ├─ Drawing/               # CADDrawing، DXFReader، DrawingDXF، LineExtractor، DrawingEdit، Drawing3D، DrawingDetails
│  │  ├─ Export/                # PlanDrawing (رسم موحّد)، DXFExport، ExportStamp، SurveyLayers، Model3D، ProjectModel3D
│  │  └─ Files/                 # ZipArchive، ProjectPackage (ملف .3EQTO)
│  ├─ App/                      # نقطة البداية، DemoMode (شاشات -demo للصور)
│  ├─ Scan/                     # المسح بـ RoomPlan، التبريد، حفظ التقدم
│  ├─ Editor/                   # المسقط 2D، العارض 3D، المسح، الخصائص
│  ├─ Trades/                   # Editor (TradeEditor، WallElevationEditor، ItemForms)، Camera (ARPlacementScreen)، Routing، Takeoff، Settings، Shared (LampLinkViews…)
│  ├─ Lighting/                 # شاشة الإضاءة (LightingScreen، LightingModel، LampLightForm، IESLibrary)
│  ├─ Views/                    # قائمة المشاريع وتفاصيل المشروع (ProjectDetailView، ProjectDetailElements…)
│  ├─ Drawings/                 # فتح المخططات وتحريرها
│  ├─ Export/                   # XLSX، OBJ، USDZ، GLB، PDF، مركز التصدير
│  ├─ Storage/                  # ProjectStore، AppFolders، SettingsStore
│  ├─ Widget/ و ThreeEPlanWidget/  # الويدجت (app group: group.com.essam.3E.plan)
│  ├─ Resources/                # AI_README (شرح ملف المشروع للأدوات الخارجية) و build_whitebox.py، و viewer.js (مولَّد في البناء، غير محفوظ في Git)
│  └─ Localizable.xcstrings     # الترجمات القديمة (المفاتيح بالإنجليزية)
├─ ThreeEPlanTests/             # اختبارات XCTest (تعمل على المحاكي في البناء)
├─ TestsLinux/                  # main.swift (check(...)) و run.sh: يُترجم ملفات Core بالاسم ويشغّل الاختبارات
├─ web/
│  ├─ core/                     # النواة كـ WebAssembly
│  │  ├─ prepare.sh             # ينسخ Core إلى Sources/E3Core/Shared (مولَّد، لا يُعدَّل يدويًا)
│  │  ├─ Package.swift
│  │  └─ Sources/E3Core/Bridge/ # الدوال التي تناديها الصفحة: Entry، System، PlanCalls، TradeCalls، FileCalls، DrawingCalls، LightCalls، Shims
│  └─ site/                     # الموقع: Vite + TypeScript + Preact + signals + three.js
│     ├─ scripts/strings.mjs    # يحوّل Localizable.xcstrings ورقم الإصدار إلى src/generated
│     ├─ scripts/smoke.mjs      # يشغّل النواة على مشروع العينة في Node (فحص في البناء)
│     ├─ vite.viewer.config.ts  # يبني برنامج ملف العرض src/viewer إلى public/viewer.js (npm run viewer)
│     └─ src/                   # viewer/ (ملف العرض: main.tsx، light.ts، plan.ts، viewer.css)، stage3d.ts (المشهد 3D المشترك)، core.ts (استدعاء النواة)، state.ts، store.ts (IndexedDB)، i18n.ts، project.tsx، plan2d.tsx، view3d.tsx، trades.tsx، forms.tsx، wires.ts، lighting.tsx، lamps.tsx، links.tsx، stairs.tsx، drawings.tsx، cad*.tsx، takeoff.tsx، exports.tsx…
├─ .github/workflows/
│  ├─ ios.yml                   # «Build and test»: اختبارات Linux + viewer.js بـ Node + بناء IPA + اختبارات المحاكي + صور الشاشات
│  └─ web.yml                   # «Web site»: بناء النواة WebAssembly + الموقع + النشر على gh-pages
├─ Design/                      # أيقونة التطبيق: الأصل AppIcon-3E-source.webp و make_icons.py يطلع منه أيقونات الآيفون والويب
└─ docs/                        # ROADMAP_AR.md (الخطة وتفاصيل كل إصدار حتى 0.20) وهذا الملف
```

---

## 6. قواعد كتابة الكود

1. **النواة `ThreeEPlan/Core`:**
   - لا تستورد UIKit أو ARKit أو SwiftUI أو RealityKit. لأنها تُبنى على Linux وعلى WebAssembly.
   - على الويب يُستبدل `import Foundation` بـ `FoundationEssentials` (من `prepare.sh`). يعني لا `NumberFormatter` ولا `DateFormatter` ولا ما يحتاج ICU. الموجود بديلًا صغيرًا في `web/core/Sources/E3Core/Bridge/Shims.swift`.
   - **أي ملف جديد في Core لازم يُضاف بالاسم إلى `TestsLinux/run.sh`**، وإلا تفشل اختبارات Linux (حدث هذا مع `LampLinks.swift`).
   - `prepare.sh` ينسخ كل ملفات Core تلقائيًا للويب (ما عدا `CoolScan.swift`).
   - وضع اللغة Swift 5 (`SWIFT_VERSION 5.0` في iOS و`.swiftLanguageMode(.v5)` في الويب).
   - تجنّب سلاسل الحساب الطويلة في تعبير واحد، خاصة `Vec2`/`Vec3` داخل `map`. المترجم يتوقف بخطأ «unable to type-check in reasonable time». قسّمها إلى متغيرات قصيرة بأنواع صريحة.
   - تجنّب في Swift: `let room = room(of:)` (اسم المتغير مثل الدالة)، و`.case` غامض داخل closures.
2. **النصوص:** `tr("English", "عربي")` في Swift (`Core/Model/AppText.swift`)، و`tr('English', 'عربي')` في الويب (`i18n.ts`). المفاتيح القديمة في `Localizable.xcstrings`، والويب يقرأها عبر `strings.mjs`.
3. **ميزة جديدة = ثلاثة أماكن غالبًا:**
   - المنطق في Core.
   - دالة في الجسر: `t["name"] = { data in … }` في ملف `*Calls.swift` المناسب داخل `web/core/Sources/E3Core/Bridge/`، وتُنادى من الصفحة بـ `call('name', payload)` (`web/site/src/core.ts`).
   - الواجهة في `web/site/src` **وفي** شاشات SwiftUI في `ThreeEPlan/`.
4. **مشروع Xcode غير محفوظ في المستودع.** يُولَّد من `project.yml` بـ XcodeGen، وهو يضم كل ما في `ThreeEPlan/**`. أي ملف Swift جديد يدخل تلقائيًا ولا يحتاج تسجيلًا.
5. **الاختبارات:**
   - أضف فحوصًا في `TestsLinux/main.swift` بـ `check(condition, "وصف")` لكل منطق جديد في Core.
   - أضف XCTest في `ThreeEPlanTests` عند الحاجة.
6. **وضع العرض التجريبي (للصور بدون جهاز):** التطبيق في نسخة Debug يقبل `-demo <screen>`، فيفتح مشروع العينة على شاشة معينة.
   - الشاشات الحالية: `model`، `plan`، `note`، `export`، `door`، `light`، `lightday`، `lightin`، `lightinday`، `lightlamp`، `lightswitches`، `lightmap`، `lightlinks`، `lightfrom`، `linkcard`.
   - الصور التي يلتقطها البناء محددة في سطر `for S in …` داخل `ios.yml`، خطوة «Pictures of the lighting screen». غيّرها لتصوّر الشاشة التي عدّلتها.
7. على الويب في وضع التطوير يوجد `window.e3 = {core, store, pdf, exports, openFile, session}` للفحص من الـ console.

---

## 7. البناء والاختبار

### 7.1 على GitHub Actions (الطريقة الأساسية)
| الـ workflow | متى يعمل | ماذا يفعل | المدة |
|---|---|---|---|
| **Build and test** (`ios.yml`) | كل push على `main` أو `phase-*/**`، **ما عدا** لو التغيير في `web/**` فقط. ويعمل على PR إلى main | 1. «Core tests (Linux)»: `bash TestsLinux/run.sh` على `swift:6.0-jammy`. 2. «iOS build»: على `macos-15`: Node 24 يبني `viewer.js` وينسخه إلى `ThreeEPlan/Resources/`، ثم XcodeGen، بناء Release غير موقّع، توقيع ad-hoc للتطبيق والويدجت، artifact باسم **`3Eplan-unsigned-ipa`**، اختبارات XCTest على محاكي، ثم صور الشاشات artifact باسم **`lighting-pictures`** | 25–30 دقيقة |
| **Web site** (`web.yml`) | push يغيّر `web/**` أو `ThreeEPlan/Core/**` أو `ThreeEPlan/Export/**` أو `ThreeEPlan/Resources/**` أو `Localizable.xcstrings` أو `project.yml` | يبني النواة بـ Swift 6.4.3 وwasm SDK (وتُحفظ في الكاش حسب بصمة المصادر)، ثم `wasm-opt` وgzip إلى `core.bin`، ثم `smoke.mjs`، ثم `npm run build`. **وينشر على فرع `gh-pages` فقط من `main` أو `phase-3/web`** | 2–6 دقائق (أطول لو تغيرت النواة) |

ملاحظات:
- كل workflow يلغي التشغيل الأقدم على نفس الفرع (`cancel-in-progress`).
- لو عملت فرعًا جديدًا وتريد نشر الموقع منه، أضفه في شرط خطوة «Publish» في `web.yml`.
- لو كان التعديل وثائق فقط، أضف `[skip ci]` في رسالة الـ commit لتوفير بناء الثلاثين دقيقة.
- حدث مرة أن GitHub لم يخصص جهاز Mac لساعات، فنُقل البناء من `macos-15-intel` إلى `macos-15`.

أوامر مفيدة (`gh` مسجّل بحساب له صلاحية الكتابة):
```bash
gh run list --branch phase-3/web --limit 5
gh run view <id> --json jobs --jq '.jobs[]|.name+" "+.status+" "+(.conclusion//"")'
gh run view <id> --log-failed            # أو: gh api --allow-escape-sequences repos/3EGY/3Eplan/actions/jobs/<job>/logs
gh run download <id> -n 3Eplan-unsigned-ipa -D ipa
gh run download <id> -n lighting-pictures -D pictures
```

### 7.2 تشغيل الموقع محليًا (أي جهاز: Windows أو Mac أو Linux)
المطلوب: git وNode 24 وnpm. لا يلزم Swift.
```bash
git clone https://github.com/3EGY/3Eplan.git && cd 3Eplan
git checkout phase-3/web
cd web/site && npm ci && cd ../..
# النواة المبنية جاهزة في فرع gh-pages: انسخها بدل بنائها
git fetch origin gh-pages
git show origin/gh-pages:core.bin > web/site/public/core.bin
cd web/site
npm run dev -- --port 5199 --strictPort      # http://localhost:5199
npm run check                                 # فحص TypeScript
npm run build                                 # بناء كامل (dist/)
```
- **مهم:** `core.bin` يجب أن يطابق مصادر Swift. بعد تعديل Core: ارفع التعديل، وانتظر «Web site»، ثم انسخ `core.bin` من `gh-pages` من جديد، ثم شغّل `node scripts/strings.mjs` وأعد تحميل الصفحة.
- **الإعداد المستخدم في تطبيق Claude Desktop** (ملف `.claude/launch.json` محلي غير مرفوع):
  ```json
  {"version":"0.0.1","configurations":[{"name":"web","runtimeExecutable":"npm","runtimeArgs":["--prefix","web/site","run","dev","--","--port","5199","--strictPort"],"port":5199}]}
  ```
- مسارات الصفحة:
  - `#/p/<project-id>` للمشروع.
  - `#/p/<project-id>/trades/electrical` لمحرر التخصصات.
  - داخل المشروع: تبويب «المسح والمقاسات»، ثم «الإضاءة» أو «المخطط الأفقي» أو «نموذج ثلاثي الأبعاد».

### 7.3 بناء النواة أو اختبارات Linux محليًا (اختياري، يحتاج Swift)
- اختبارات النواة: `bash TestsLinux/run.sh`. تحتاج Swift 6.0 على Linux أو Mac، أو Docker: `docker run --rm -v "$PWD":/w -w /w swift:6.0-jammy bash TestsLinux/run.sh`.
- النواة WebAssembly: نفس أوامر `web.yml` (Swift 6.4.3، وتثبيت wasm SDK بالـ checksum المكتوب هناك، ثم `bash web/core/prepare.sh`، ثم `swift build -c release --swift-sdk <sdk> -Xswiftc -Osize`).

### 7.4 على جهاز Mac (لو توفر)
```bash
brew install xcodegen && xcodegen generate
open ThreeEPlan.xcodeproj    # اختر فريق التوقيع وشغّل على آيفون فيه LiDAR
```

---

## 8. الإصدار والتسليم (خطوات كل نسخة)

1. ارفع رقم الإصدار في `project.yml`: `MARKETING_VERSION` (مثل `"0.25.0"`) و`CURRENT_PROJECT_VERSION` (رقم البناء +1، مثل `"27"`). الموقع يقرأ الإصدار من نفس الملف.
2. لو تغيّرت شاشة آيفون، حدّث قائمة صور `-demo` في `ios.yml`.
3. اعمل commit وpush على `phase-3/web` (الخطوات في القسم 9)، وانتظر نجاح «Build and test» و«Web site».
4. نزّل `3Eplan-unsigned-ipa` و`lighting-pictures`، **وانظر إلى الصور** بنفسك.
5. تأكد من بيانات الملف:
   ```bash
   python - 3Eplan-unsigned.ipa <<'EOF'
   import zipfile, plistlib, sys
   z = zipfile.ZipFile(sys.argv[1])
   n = [x for x in z.namelist() if x.count('/') == 2 and x.endswith('.app/Info.plist')][0]
   p = plistlib.loads(z.read(n)); print(p['CFBundleShortVersionString'], p['CFBundleVersion'], p['CFBundleIdentifier'])
   EOF
   ```
   يجب أن يطبع الإصدار ورقم البناء الجديدين و`com.essam.3E.plan`.
6. سمِّ الملف `3Eplan-<الإصدار>-<البناء>-unsigned.ipa`، واحفظه في مجلد باسم `<الإصدار>-<البناء>`. على الجهاز الحالي المجلد هو `D:\Claude\3Eplan-IPA\`. على جهاز آخر اختر مجلدًا مماثلًا وأخبر صاحب المشروع بمكانه.
7. سلّم الملف والصور مع شرح عربي قصير: ما الجديد، وأين تجده في التطبيق، وما لم يُجرَّب.
8. الموقع يُنشر تلقائيًا. تأكد أن آخر commit في `gh-pages` رسالته `Site of <sha>` لآخر تعديل.

---

## 9. Git وGitHub

- **حساب الرفع:** المستودع ملك `3EGY`. الرفع يحتاج حسابًا له صلاحية كتابة (`gh auth login` ثم `gh auth switch` لو عندك أكثر من حساب). الحساب `esshoo` ليس له صلاحية كتابة.
- **اسحب دائمًا قبل التعديل** (`git pull`). صاحب المشروع أصلح خطأ بناء مرة بنفسه مباشرة على GitHub.
- **أضف الملفات بأسمائها** (`git add path/to/file …`). **لا تستخدم `git add -A` ولا `git add .`**. مجلد `.claude/` المحلي وأي ملفات شخصية لا تُرفع (المستودع عام).
- رسائل الـ commit بالإنجليزية، وتصف ما تغيّر للمستخدم، مثل: `iPhone: choose the lamps of each switch button…`. عند العمل بـ Claude Code تنتهي الرسالة بسطر `Co-Authored-By` الذي يحدده التطبيق.
- طلبات الدمج إلى `main` **فقط بموافقة صاحب المشروع**. آخر PR مدموج هو رقم 1 (0.9.0). كل فروع `phase-0` حتى `phase-2/*` موجودة داخل `phase-3/web`.
- فرع `gh-pages` يُكتب آليًا من البناء. لا تعدّله يدويًا.
- لا تشغّل أوامر هدّامة (`push --force` على فرع عمل، `reset --hard`، حذف فروع) بدون موافقة.

---

## 10. قائمة البدء على جهاز جديد

1. ثبّت: git، و[GitHub CLI](https://cli.github.com/)، وNode 24، وPython 3 (لفحص ملف IPA).
2. `gh auth login` بحساب له صلاحية الكتابة على `3EGY/3Eplan`.
3. `git clone https://github.com/3EGY/3Eplan.git` ثم `git checkout phase-3/web`.
4. جهّز الموقع (القسم 7.2) وتأكد أنه يفتح على `http://localhost:5199` بدون أخطاء في الـ console.
5. اقرأ هذا الملف، ثم `docs/ROADMAP_AR.md`، ثم `README.md`.
6. نماذج الذكاء الاصطناعي:
   - **Claude Code** يقرأ `CLAUDE.md` تلقائيًا (وهو يحمّل `AGENTS.md`).
   - **Codex** وأغلب الأدوات الأخرى تقرأ `AGENTS.md`.
   - كلاهما يحيل إلى هذا الملف.
7. ملفات IPA القديمة محفوظة على الجهاز القديم فقط (`D:\Claude\3Eplan-IPA\`). ويمكن تنزيل أي نسخة سابقة من artifacts البناء على GitHub طالما لم تنتهِ مدة حفظها.
8. مشاريع الويب في متصفح الجهاز القديم لا تنتقل وحدها. صدّرها كـ `.3EQTO` وافتحها في الجديد.

---

## 11. مراجع داخل المستودع

- [`docs/ROADMAP_AR.md`](ROADMAP_AR.md): القرارات، وجدول مصدر كل ميزة، ونموذج البيانات، والقواعد (مثل «المفتاح على بعد 20 سم من الباب»)، والمراحل، وتفاصيل كل إصدار حتى 0.20.
- [`README.md`](../README.md): وصف الميزات بالعربية والإنجليزية، والبناء، والهوية.
- `ThreeEPlan/Resources/AI_README_ar.md` و`AI_README_en.md`: شرح ملف المشروع للأدوات الخارجية (يُضمَّن في الحزمة الكاملة).
- `.github/workflows/ios.yml` و`web.yml`: الحقيقة النهائية عن طريقة البناء.
