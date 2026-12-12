# 3Eplan

تطبيق آيفون يستخدم حساس LiDAR لمسح الغرف، ويُخرج نموذجًا ثلاثي الأبعاد ومخططًا بالأبعاد للحوائط والأبواب والشبابيك. تُضاف إليه عناصر التخصصات (كهرباء، سباكة، دهانات، نجارة، فرش) بالكاميرا أو على المخطط، ويُستخرج منه حصر الكميات.

هذا المستودع هو **المشروع الموحّد**. يجمع أفضل ما في 3Eplan وتطبيق 3EQTO (النسختين). الخطة الكاملة ومراحلها في [docs/ROADMAP_AR.md](docs/ROADMAP_AR.md). ومن يكمل العمل (مطوّر أو نموذج ذكاء اصطناعي) يبدأ بملف التسليم [docs/HANDOFF_AR.md](docs/HANDOFF_AR.md).

## الحالة الحالية (الإصدار 0.20: التخصصات ومركز التصدير ونسخ العناصر وإضافة الغرف وحفظ تقدم المسح وتعديل الحوائط ومجلد التطبيق وملف المشروع وفتح المخططات وأدوات الحائط والويدجت ومحرر المخططات والمخطط ثلاثي الأبعاد والآيباد والتبريد وتوفير الطاقة والمطابقة السريعة واتجاه الشمال وتثبيت المخطط على الحوائط الحقيقية ورموز الأوتوكاد والأشكال الحقيقية والتمديدات التلقائية والأسلاك)

موجود الآن:
- مسح غرف متعددة في جلسة واحدة ودمجها تلقائيًا (Apple RoomPlan + `StructureBuilder`). الأثاث والأدوات الصحية التي يتعرف عليها المسح تُسجَّل عناصرَ قائمة.
- **إضافة غرف لمشروع قائم**: «إضافة غرف» في المشروع. يحاول التطبيق أولًا التعرّف على الغرف القديمة بالخريطة المكانية المحفوظة، فتنزل الغرف الجديدة في مكانها الصحيح تلقائيًا. وإن لم يتعرّف عليها، تضغط الباب المشترك في المخطط القديم ثم نفس الباب في الغرف الجديدة فتُربط عنده، مع سحب ولف للضبط. الحائط الممسوح من الجهتين يصير حائطًا واحدًا مشتركًا، والباب المشترك لا يتكرر، وكل العناصر والأكواد تكمل بعد الموجود. ويمكن التراجع عن آخر إضافة.
- **حفظ تقدم المسح**: كل غرفة تنتهي منها تُحفظ على الجهاز مع اسمها وصورها والخريطة المكانية، فلا يضيع المسح لو خرجت منه أو أُغلق التطبيق أو جاءت مكالمة. زر الخروج يعرض «احفظ واخرج». في قائمة المشاريع يظهر «مسح لم يكتمل» مع «أكمل المسح» (يتعرّف على الغرف المحفوظة فتكمل الغرف التالية في مكانها، وإن لم يتعرّف عليها تُربط الغرف الجديدة عند باب مشترك) و«افتحه كمشروع» (يبني المخطط من الغرف المحفوظة كما هي).
- **تعديل الحوائط** (في المسقط وفي النموذج 3D): اضغط على الحائط فتظهر أدواته: **تحريك** (بالسحب أو بالسنتيمتر أو بكتابة المسافة)، **الطول** (زيادة أو نقصان من الطرف الأيسر أو الأيمن، مع اختيار أن تتحرك الحوائط المتصلة أو لا)، **السُمك** و**الارتفاع** (زيادة ونقصان، ومربوطان بإعدادات المباني إلى أن تزيل الارتباط)، **التدوير** (لليسار أو لليمين حول أحد الطرفين بخطوة من 1 إلى 50 سم، مع التقاط الزوايا أو بدونه). كل خطوة تظهر فورًا في المسقط والنموذج، وزر واحد يرجّع سلسلة الخطوات. الحذف وإضافة حائط جديد والتراجع كما هي.
- **التسجيل بالكاميرا بعد المسح مباشرة** (من 3EQTO): تضغط على مكان البريزة أو المفتاح أو الحوض الحقيقي فيُسجَّل في المخطط بموضعه وارتفاعه. تُحفظ خريطة مكانية للغرفة لتعمل الكاميرا لاحقًا في المشروع نفسه.
- **خمسة تخصصات** بقوائم متداخلة (تخصص ← مجموعة ← عنصر): كهرباء، سباكة، دهانات وتشطيبات، نجارة، فرش. لكل عنصر حالة: قائم أو مقترح.
- **القواعد**: المفتاح على 120 سم وعلى بُعد 20 سم من الباب من جهة المقبض. البريزة في مكان مفتاح تُزاح يمينًا أو يسارًا أو تنزل أسفله. لا يوضع عنصر مقترح داخل باب أو شباك. العناصر المتجاورة تُجمع على وش واحد.
- **واجهة الحائط** كما تراه من داخل الغرفة: اضغط للإضافة، واسحب للنقل، وحرّك بالسنتيمتر، وانتقل إلى الحائط التالي.
- **نسخ العناصر**: زر «نسخ» في بطاقة العنصر ثم اضغط مكان كل نسخة على أي حائط أو داخل أي غرفة. يُنسخ الوش كاملًا (مفتاح وبريزة مثلًا) بنفس الارتفاعات والترتيب، ولكل نسخة كود جديد، ولا توضع نسخة مقترحة داخل باب أو شباك. وفي واجهة الحائط زر «نسخة بجانبه».
- **الحصر** لكل تخصص ولكل غرفة: أعداد القائم والمقترح، وأطوال المسارات، ومساحات الحوائط والأسقف والأرضيات بعد خصم الفتحات، والدهان باللتر مع الهالك، والوزرة. يُصدَّر إلى Excel.
- **الإعدادات** لكل تخصص: الارتفاعات القياسية، وقاعدة الباب، والبريزة والمفتاح، والمواسير، والدهان.
- تنظيف الحوائط، واكتشاف الأعمدة، وتعديل الأبواب والشبابيك، والملاحظات، والقياسات، وصور الموقع.
- **مركز التصدير** (من 3EQTO): ملف PDF بالطبقات (طبقات حقيقية تُظهر وتُخفى في قارئ PDF، وصفحة لكل تخصص، وفهرس للطبقات)، وملف DXF لأوتوكاد 2007 بالمليمتر بالطبقات نفسها، وصورة PNG، وحصر Excel، وقوائم CSV، والحزمة الكاملة ZIP (مع نموذج OBJ/USDA/GLB وscene.json وسكربت Blender). يُطبع داخل كل ملف اسم البرنامج 3Eplan واسم المشروع وتاريخ الإنشاء وتاريخ ووقت التصدير، ويُسمّى الملف باسم المشروع كما هو مسجّل.

- **مجلد التطبيق في «الملفات»**: كل ما يحفظه التطبيق في «الملفات › على الـ iPhone › 3Eplan»: `Projects` (مجلد لكل مشروع باسمه، فيه `project.json` والصور والمسح الأصلي والخريطة المكانية)، و`Exports` (نسخة من كل ملف تصدّره، في مجلد باسم المشروع)، و`Unfinished Scans` (المسح الذي لم يكتمل). زر «اعرضها في الملفات» يفتح المجلد مباشرة.
- **ملف المشروع `.3EQTO`**: المشروع كاملًا بكل تفاصيله في ملف واحد مضغوط (ZIP): المخطط والعناصر والصور والمسح الأصلي والخريطة المكانية والنسخ الاحتياطية، مع `manifest.json` يصف المشروع. يُصدَّر من مركز التصدير أو بالسحب على المشروع في القائمة، ويُفتح بالضغط عليه في «الملفات» أو بـ AirDrop أو من زر الاستيراد. لو كان المشروع موجودًا على الجهاز تختار «استبدله» أو «احتفظ بالاثنين».
- **فتح المخططات** (DXF وPDF والصور): من «فتح مخطط» في قائمة المشاريع أو بالضغط على الملف في «الملفات». ملف DXF يُقرأ بطبقاته وألوانها والبلوكات والأقواس والدوائر والنصوص العربية ووحدة الرسم. ملف PDF المرسوم ببرنامج تُقرأ خطوطه كما هي، والممسوح ضوئيًا يُعامل كصورة. **صورة المخطط** (من «الملفات» أو الصور) تُستخرج منها الخطوط: تحويل للأبيض والأسود، ثم تنحيف، ثم تتبع وتبسيط، ثم تعديل الخطوط شبه الأفقية والرأسية ووصل الأركان، مع أزرار لدرجة الحبر وأقل طول للخط. بعد الفتح: تكبير وتحريك، وإظهار وإخفاء الطبقات، و**القياس** (طول ومساحة مع الالتصاق بأطراف الخطوط)، و**المقياس** (بنقطتين ومسافة حقيقية، أو مقياس الورق للـ PDF، أو وحدة ملف DXF)، و**التصدير** إلى DXF لأوتوكاد (بالمليمتر) أو PDF أو صورة. المخططات تُحفظ في `Drawings/<الاسم>/` ومعها الملف الأصلي.
- **مكان التسجيل بالكاميرا**: قبل فتح الكاميرا (من «بالكاميرا» أو من داخل أي تخصص) تختار الغرفة أو الحائط من المسقط أو من القوائم. الحائط هو الأدق: الكاميرا تقبل الضغط عليه وحده (حتى من خلال باب) ويظهر بلون برتقالي، والغرفة تقبل حوائطها وأرضيتها وسقفها فقط، والعناصر تُسجَّل في الغرفة المختارة حتى على حائط مشترك. داخل الكاميرا شريط يعرض المكان وزر «تغيير».
- **صور مصغرة ومجسم يدور**: لكل مشروع صورة ثلاثية الأبعاد في القائمة، ولكل مخطط صورة لخطوطه. آخر مشروع يظهر أعلى القائمة كمجسم 3D يدور ببطء، والضغط المطوّل على أي مشروع يعرض مجسمه يدور.
- **ويدجت الشاشة الرئيسية**: «المشاريع الأخيرة» بثلاثة أحجام (صغير: آخر مشروع، متوسط: آخر 3، كبير: آخر 6) بصورها ثلاثية الأبعاد وزر «جديد»، وويدجت «مشروع جديد» للشاشة الرئيسية وشاشة القفل. الويدجت يقرأ المشاريع من مجلد مشترك (App Group)، فلو لم يسمح التوقيع بذلك يظهر زر «مشروع جديد» فقط.
- **محرر المخططات**: زر «تحرير» في أي مخطط (وخاصة المستخرج من صورة) يفتح محررًا كاملًا: تحديد بالضغط أو بمستطيل (لليمين يحدد ما بداخله ولليسار ما يلمسه كما في أوتوكاد)، نقل بالسحب مع الالتقاط والتعامد، تدوير 90° أو بأي زاوية، نسخ وقص ولصق وتكرار وحذف، ممحاة تمسح ما تمر عليه فقط أو خطوطًا كاملة، رسم خطوط متتالية ومستطيلات ودوائر ونصوص مع التقاط الأطراف والمنتصفات وكتابة الطول والزاوية، «تنظيف» يجعل الخطوط المائلة قليلًا مستقيمة ويصل أجزاء الخط الواحد ويغلق الفجوات عند الأركان، «وصل الركن» لخطين، طبقات جديدة ونقل العناصر بينها، وتراجع وإعادة. إصبع واحد للأداة وإصبعان للتحريك والتكبير.
- **المخطط ثلاثي الأبعاد**: زر «3D» في أي مخطط يعرضه مجسمًا يدور بالإصبع. لكل طبقة دورها (حوائط، أعمدة، أبواب، شبابيك، أثاث، أرضية أو بلاطة، خطوط على الأرض، أو لا تظهر) وارتفاعها وسماكتها ومنسوبها ولونها، ويُخمَّن الدور من اسم الطبقة. الحائط المرسوم بخطين متوازيين يصبح حائطًا مصمتًا. ويُصدَّر المجسم GLB وOBJ وUSDZ.
- **مجسم المشروع بكل التخصصات**: في مركز التصدير «المجسم ثلاثي الأبعاد بكل التخصصات» (GLB وOBJ وUSDZ): الحوائط بفتحاتها والأرضيات والأسقف والأبواب والشبابيك والعناصر الممسوحة، وكل عناصر ومسارات الكهرباء والسباكة والنجارة والفرش، ولكل عنصر كوده ونوعه وشبكته وحالته وغرفته وارتفاعه ومقاسه وملاحظاته. وهو أيضًا داخل الحزمة الكاملة.
- **الآيباد والقلم والماوس**: التطبيق يعمل على الآيباد بكامل الشاشة وبكل الاتجاهات. في محرر المخططات: قلم الآيباد يرسم والإصبع يحرّك، والنقر المزدوج على القلم للممحاة؛ الماوس والتراك باد للنقر والسحب، والتمرير يحرّك، و⌘ + التمرير أو القرص يكبّر، والزر الأيمن ينهي الرسم أو يحدد؛ واختصارات لوحة المفاتيح (⌘Z و⇧⌘Z و⌘C/X/V/D/A وDelete وEsc وReturn، وV/L/R/C/T/E للأدوات، وO للتعامد وS للالتقاط). وسهما التراجع والإعادة فوق المخطط.
- **فحص الويدجت**: في الإعدادات قسم «ويدجت الشاشة الرئيسية» يبيّن هل الويدجت موجود داخل التطبيق المثبت وهل يصل للمشاريع، وكيف يُضاف.
- **طبقات PDF**: ملفات PDF التي بها طبقات (مثل المصدَّرة من أوتوكاد) تُفتح بطبقاتها وأسمائها وألوانها والمخفي منها، مثل DXF. وتصدير المخطط إلى PDF صار بطبقات أيضًا.
- **الشاشة والكشاف**: في الإعدادات «إبقاء الشاشة مضاءة»: إيقاف، أو أثناء المسح والكاميرا، أو دائمًا طالما التطبيق مفتوح. وفي شاشة المسح والكاميرا زر للكشاف: إيقاف ← تشغيل ← تلقائي (يشتعل في الظلام).
- **التبريد وتوفير الطاقة أثناء المسح**: قسم في الإعدادات (إيقاف / تلقائي عند السخونة أو وضع الطاقة المنخفضة / دائمًا). في شاشة المسح مقياس حرارة ملوّن (أخضر، أصفر، برتقالي، أحمر)، وعند العمل: **معاينة خفيفة** (الكاميرا بـ 30 إطارًا ورسم ثنائي الأبعاد صغير للغرفة بدل المجسم الحي، مع تعليمات المسح)، وشاشة أخفت، وصور تلقائية أقل (وتتوقف عند السخونة)، والكشاف ينطفئ عند السخونة، وتنبيه عند الشحن أثناء المسح. عند السخونة يطلب المسح إنهاء الغرفة (وينهيها بعد دقيقة)، ثم يحفظها ويستريح والكاميرا وحساس العمق متوقفان والشاشة شبه مطفأة حتى يبرد الجهاز، ثم يتعرّف على الغرف من جديد ويكمل في نفس الإحداثيات. وعند الحرارة الحرجة يفعل ذلك فورًا قبل أن يوقف iOS الكاميرا. قوة أشعة حساس العمق نفسها لا يستطيع أي تطبيق تغييرها.
- **المطابقة السريعة واتجاه الشمال**: الكاميرا في مشروع محفوظ تحاول التعرّف على الغرفة من الخريطة المكانية لثوانٍ قليلة، ثم (أو فورًا بزر «طابق الآن بضغطتين») تطابق المكان بضغطتين: تواجه الحائط البرتقالي وتضغط على طرفيه عند الركنين، فيُحسب دوران المخطط وموضعه، ويُقاس طول الحائط للتأكد، وتُؤخذ الأرضية من الكاميرا. يعمل حتى في المشاريع التي ليس لها خريطة مكانية. التطبيق يسجّل **اتجاه الشمال** من بوصلة الهاتف أثناء المسح وكلما كانت الكاميرا مطابقة، ويتحسن مع الاستخدام؛ ومنه يختار الحائط الذي تواجهه تلقائيًا، ويقول لك «استدر لليسار 80°»، ويسمّي الحائط (حائط الشمال الشرقي مثلًا)، وينبّه إن ضغطت حائطًا آخر. سهم الشمال يظهر على المخطط وفي ملفات PDF وDXF، وزر «إعادة المطابقة» في الكاميرا.
- **التمديدات الكهربائية والسباكة**: زر «تلقائي» في وضع التمديدات يرسم كل التمديدات: من البواط إلى المفاتيح والبرايز، وبين البرايز، ومن المفتاح إلى الإضاءة ثم بين وحدات الإضاءة، ومن مفتاح التكييف / السخان إلى الجهاز وإلى الطبلون، ومن الغرفة إلى الطبلون، ومن مخارج الإنترنت إلى صندوق الشبكة، والمياه من المحبس والسخان، والصرف إلى الصفاية وغرفة التفتيش. التمديد يطلع من النقطة إلى السقف (أو ينزل تحت الأرض إذا حُدد «أرضي») ثم يمشي بخطوط مستقيمة وزوايا قائمة في مجموعات تشترك في المسار. لكل تمديد أسلاكه (العدد والوظيفة والمقاس واللون) ويظهر ذلك عند اختيار أي عنصر أو أي ماسورة. قائمة للتمديدات اليدوية والإضافية (مثل بين البرايز داخل الغرفة) والتلقائية حسب الغرض، والتمديدات اليدوية أو التي عدّلتها تبقى عند إعادة الرسم. في المخطط وPDF وDXF: خطوط متوازية للتمديدات المشتركة، خط متقطع للأرضي، شرطة لكل سلك، الكود والقطر والأسلاك، وعلامة الصعود والنزول؛ وفي الـ 3D مواسير بجانب بعضها. الحصر: أطوال الخراطيم لكل قطر، والأسلاك لكل مقاس ولون (مع الطول المتروك في العلب)، والكابلات، وورقة «التمديدات» في ملف Excel. وفي الإعدادات لكل نوع تمديد: تلقائي أم لا، القطر، أرضي أم سقف، والأسلاك.
- **رموز أوتوكاد وأشكال حقيقية**: كل عنصر له رمز أوتوكاد في المخطط (المفتاح بذراعه وعلاماته حسب عدد الأزرار، البريزة بنصف دائرة، الإضاءة بعلامة ×، الإنترنت بمثلث، المحبس، الصفاية…) والأثاث والأدوات الصحية والنجارة مرسومة بمقاسها الحقيقي (سرير بمخدات، كنبة بمساند، قاعدة حمام، حوض، مطبخ). نفس الرموز في التطبيق وفي PDF وDXF. وفي الـ 3D والكاميرا أشكال قريبة من الحقيقة (لوحة المفتاح بأزرارها، البريزة بفتحاتها، إضاءة مضيئة، تكييف سبليت، أسرّة وكنب ودواليب)، وواجهة الحائط تعرض شكل العنصر من الأمام. في الإعدادات لكل تخصص: حجم الرموز، ولون كل شبكة، ومقاس ولون كل عنصر مع معاينة للرمز وللشكل الثلاثي الأبعاد.
- **تثبيت المخطط على الحوائط الحقيقية**: بعد الضغطتين يقرأ التطبيق أسطح الحوائط التي يكتشفها الحساس ويطابق حوائط المخطط عليها (الدوران والمسافة)، فيصل الخطأ إلى نحو سنتيمتر بدل بضعة سنتيمترات من الضغط، ويتحسن مع كل حائط تراه الكاميرا («مثبّت على حائطين حقيقيين»). المجسم مربوط بنقطة ارتكاز في ARKit فيتبع تصحيحاته ولا ينجرف. وبعد مطابقة جيدة تحفظ الكاميرا خريطة مكانية خاصة بها في المشروع تعرف موضع المخطط، فتتعرّف على الغرفة وحدها في المرة التالية خلال ثوانٍ (خريطة المسح الأصلية لا تتغير).

الواجهة بالعربية والإنجليزية.

## المتطلبات

- آيفون فيه LiDAR (iPhone 12 Pro وما بعده من فئة Pro)، وiOS 18 أو أحدث.
- على الأجهزة بدون LiDAR يعمل التطبيق، لكن يعرض المشروع التجريبي فقط.

## البناء

**على GitHub:** كل Push على `main` أو على فرع `phase-*` يشغّل [Build and test](.github/workflows/ios.yml). الخطوات:
1. اختبارات النواة على Linux.
2. بناء التطبيق.
3. رفع `3Eplan-unsigned.ipa` كملف ناتج (Artifact).
4. تشغيل اختبارات XCTest على محاكي.

الـ IPA غير موقّع، ويُثبَّت بعد توقيعه (مثلًا بـ Sideloadly).

**على Mac:**
```bash
brew install xcodegen
xcodegen generate
open ThreeEPlan.xcodeproj
```
اختر فريق التوقيع الخاص بك في Signing & Capabilities، ثم شغّل على آيفون حقيقي. المسح لا يعمل على المحاكي.

**اختبارات النواة:** `bash TestsLinux/run.sh` (تحتاج `swiftc` فقط).

## الهوية

| البند | القيمة |
|---|---|
| الاسم الظاهر | 3Eplan |
| Bundle ID | `com.essam.3E.plan` |
| Target / Scheme | `ThreeEPlan` |

المعرّف جديد، فيُثبَّت التطبيق بجانب 3EQTO وبجانب نسخ 3Eplan القديمة. المشاريع المحفوظة في النسخ القديمة لا تنتقل تلقائيًا.

## هيكل المشروع

| المجلد | المحتوى |
|---|---|
| `ThreeEPlan/App` | نقطة البداية، النصوص المشتركة، وضع العرض |
| `ThreeEPlan/Core/Model` | `FloorPlanData`: المصدر الوحيد للبيانات (هو نفسه `scene.json`)، المشروع، المثال |
| `ThreeEPlan/Core/Geometry` | الهندسة: تنظيف الحوائط، الأعمدة، النموذج الأبيض |
| `ThreeEPlan/Scan` | مسح RoomPlan متعدد الغرف، الصور، التحويل إلى `FloorPlanData` |
| `ThreeEPlan/Editor` | العرض 3D، المخطط 2D، نوافذ تعديل الأبواب والأعمدة والملاحظات |
| `ThreeEPlan/Trades` | التخصصات: المحرر، واجهة الحائط، الكاميرا، الحصر، الإعدادات |
| `ThreeEPlan/Export` | كل صيغ التصدير |
| `ThreeEPlan/Core/Files` | ملفات ZIP (كتابة وقراءة بدون مكتبات) وملف المشروع `.3EQTO` |
| `ThreeEPlan/Core/Drawing` | نموذج المخطط المفتوح، قارئ DXF، استخراج الخطوط من الصور، وكتابة المخطط DXF |
| `ThreeEPlan/Drawings` | شاشات فتح المخطط وعرضه وقياسه وتحريره، وقراءة PDF بطبقاتها، وحفظ المخططات |
| `ThreeEPlan/Storage` | حفظ المشاريع في مجلد التطبيق، وفتح الملفات من التطبيقات الأخرى |
| `ThreeEPlan/Views` | الشاشات الرئيسية، والصور المصغرة والمجسم الذي يدور |
| `ThreeEPlan/Widget`, `ThreeEPlanWidget` | بيانات الويدجت المشتركة، وإضافة الويدجت نفسها |
| `ThreeEPlan/Resources` | سكربت Blender ودليل التصدير للذكاء الاصطناعي |
| `ThreeEPlanTests`, `TestsLinux` | الاختبارات |

ملفات `Core` لا تعتمد على UIKit أو ARKit، وتُختبر على Linux.

**اصطلاح الإحداثيات:** يد يمنى، محور **Z لأعلى** (مثل Blender)، الوحدة متر، والأرضية عند z = 0.

## الترخيص والمصدر

بُني 3Eplan في الأصل على مشروع [Shellplan](https://github.com/srmming/Shellplan) للمطور ming zeng، بترخيص MIT. إشعار حقوق المؤلف الأصلي محفوظ في [LICENSE](LICENSE).

---

## English

**3Eplan** scans rooms with the iPhone LiDAR sensor and produces a 3D model and a dimensioned floor plan of walls, doors and windows. Trade items (electrical, plumbing, paint, carpentry, furnishing) are added with the camera or on the plan, and quantity take-offs are generated from them. This repository is the single unified project that merges the best of 3Eplan and 3EQTO. The roadmap is in [docs/ROADMAP_AR.md](docs/ROADMAP_AR.md) (Arabic). Anyone continuing the work (a developer or an AI agent) starts with the handoff [docs/HANDOFF_AR.md](docs/HANDOFF_AR.md) and [AGENTS.md](AGENTS.md).

- **Requirements:** a LiDAR iPhone running iOS 18 or later. Devices without LiDAR can open the sample project only.
- **Build on GitHub:** every push to `main` or a `phase-*` branch runs [Build and test](.github/workflows/ios.yml). It runs the Linux core tests, builds the app, uploads `3Eplan-unsigned.ipa` and runs the XCTest suite on a simulator.
- **Build on a Mac:** `brew install xcodegen && xcodegen generate`, open `ThreeEPlan.xcodeproj`, set your signing team and run on a LiDAR iPhone.
- **Identity:** display name 3Eplan, bundle ID `com.essam.3E.plan`, target and scheme `ThreeEPlan`.
- **Files:** everything is saved in the app's folder in Files (On My iPhone › 3Eplan): `Projects/<project>/`, `Exports/<project>/`, `Drawings/<name>/`, `Unfinished Scans/`. A whole project, with photos, the original scan and the room map, is exported and opened as one `.3EQTO` file (a ZIP with `manifest.json` and `project.json`).
- **Drawings:** open DXF files (layers, colours, blocks, arcs, Arabic text, drawing units), vector PDF plans, and pictures of plans, whose lines are traced into straight segments. Pan and zoom, toggle layers, measure lengths and areas with snapping, set the scale (two points, PDF paper scale or DXF units), and export to DXF, PDF or PNG. Drawings are kept in `Drawings/<name>/` with the original file.
- **Wall tools** (plan and 3D): move, length at the left or right end (joined walls follow or stay), thickness and height (linked to Settings › Building until unlinked), rotate about either end in 1–50 cm steps with optional angle snapping.
- **Camera target:** pick a room or one wall (on the plan or from lists) before the camera; only it takes taps and elements go into that room.
- **Drawings in 3D:** each layer is walls, columns, doors, windows, furniture, a slab, floor lines or hidden, with height, thickness, level and colour (guessed from the layer name); double wall lines are filled solid; exported as GLB, OBJ and USDZ.
- **Project 3D model with every trade:** building, openings, scanned fixtures and every element and route with its details (GLB node extras, OBJ comments), from the export center and in the full package.
- **iPad, Apple Pencil, mouse and keyboard:** universal app; in the editor the pencil draws and a finger pans, pencil double-tap toggles the eraser, pointer hover previews and snaps, scroll pans, ⌘-scroll and pinch zoom, right click finishes or picks, and keyboard shortcuts.
- **Widget check:** Settings shows whether the widget extension and the shared folder made it into the installed app.
- **Drawing editor:** select (tap, window, crossing), move with snapping and ortho, rotate, copy/cut/paste/duplicate, brush eraser (parts or whole lines), lines/rectangles/circles/texts with typed length and angle, clean-up of traced lines, corner join, layers, undo/redo; one finger for the tool, two to pan and zoom.
- **PDF layers:** optional content groups are read as drawing layers (names, colours, hidden state); drawing PDF exports are layered too.
- **Screen and torch:** keep-awake setting (off / while scanning and using the camera / always) and a torch button (off, on, automatic) on the scan and camera screens.
- **Quick alignment and north:** a saved project's camera tries the room map for a few seconds, then (or at once) lines up with two taps on the two ends of one wall, checked against the wall's length, with the floor from the camera; it works without a room map too. North is learnt from the compass while scanning and whenever the camera is lined up (Core Motion against magnetic north and the AR camera's heading), stored in the plan (`north`), and used to pick the wall you face, tell you which way to turn and catch a wrong wall. A north arrow is on the plan and in PDF/DXF exports.
- **Runs and wiring:** `Core/Routing` lays a trade's runs automatically (`RoutePlanner`): room box to switches and sockets, socket to socket, switch to lights and light to light, AC / heater switch to its unit and to the panel, room box to the panel, IT outlets to the IT box; water from the valve and the heater, drains to the floor drain and the chamber. Runs rise into the ceiling (or drop under the floor when set), then go straight at right angles to the building, sharing trunks toward the same hub. Each run carries its conductors (role, size, colour, or a named cable); hand-drawn and edited runs are kept when laying again. `RouteDrawing` draws them the same in the app, PDF and DXF (parallel lanes, dashed under the floor, a slash per wire, labels, risers) and lays tubes side by side in 3D. The takeoff adds conduit metres by diameter and purpose, wire metres by size and colour with box slack, cables, and a Runs sheet. Settings per kind of run: automatic or not, conduit size, under the floor, wires (`WiringSettings`).
- **CAD symbols and lifelike shapes:** one symbol library (`Core/Symbols`) gives every catalog element its CAD plan symbol (IEC switch with gang ticks, socket half circle, lamp cross, data triangle, valve…) and draws furniture, fixtures and units to size; the app, PDF and DXF all use it. `ItemShapes` builds close-to-real 3D shapes (plates, rockers, glowing lights, split units, basins, beds, sofas) for the 3D model, the room viewer, the camera and the wall elevation. Settings per trade: symbol size, network colours, and per element size and main colour, with a symbol and 3D preview (`TradeLook`).
- **Locking on the real walls:** after the two taps the plan is fitted onto the vertical surfaces ARKit finds (turn and distance, about a centimetre), improving with every wall seen; it is held by an ARKit anchor so it follows ARKit's corrections, and a good alignment saves the camera's own room map with that anchor (`camera_roommap.arexperience`), so the next session recognises the room by itself. The scan's map is untouched.
- **Cooling and power saving:** Settings section (off / automatic when warm or in Low Power Mode / always) and a coloured thermometer on the scan screen. When on: a light preview (camera at 30 fps and a small 2D sketch with RoomPlan's instructions instead of the live 3D model), a dimmer screen, fewer automatic photos (none when hot), the torch off when hot and a charging warning. When hot the scan asks to finish the room (and does it after a minute), saves it and rests with the camera and depth sensor off and the screen nearly dark until the phone cools, then relocalises on the room map and goes on in the same coordinates; when too hot it does this at once. The LiDAR emitter itself can't be controlled by apps.
- **Thumbnails and widget:** 3D pictures of projects and drawings in the list, the last project turning in 3D, and home-screen widgets (recent projects in three sizes, New project on the home and lock screens) fed through the app group `group.com.essam.3E.plan`.
- **Languages:** Arabic and English. Localization keys are English.
- **Coordinates:** right-handed, Z up, metres, floor at z = 0.
- **License:** originally based on [Shellplan](https://github.com/srmming/Shellplan) by ming zeng (MIT). The original copyright notice is kept in [LICENSE](LICENSE).
