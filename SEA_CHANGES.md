# البحر والقارب (مدموج مع الدراجة)

- `vehicles/boat/BoatSplash.gd`: موجة المقدمة المتكسرة (`splash_wave`)، الرذاذ الباليستي على كرت الشاشة (`splash_spray`)، كتل الرغوة الطافية (`splash_foam`).
- `wake.gdshader`: قلب شبه أبيض للأثر يتسع ويتفرق للخلف.
- `BoatWake.gd`: حُذفت جسيمات CPUParticles القديمة.
- للأداء: `SPRAY_CAP = 2200` و`FOAM_CAP = 1100` في `BoatSplash.gd`.
- لم يُجرّب في Godot. غير متزامن أونلاين (القارب نفسه غير متزامن).

## 2026-12-26 — إعادة بناء موج القارب والرغوة وانعكاس البحر

- `addons/rivalstreet_water/`: محاكاة C++ (موج بتشتت FFT، ضغط الهيكل من قوى الطفو، دفع المروحة، رغوة وفقاعات، رذاذ). البناء: `src/build.sh` (clang + lld، بدون NDK). مكتبة arm64 فقط.
- `vehicles/boat/BoatWake.gd`: يغذي المحاكاة على خيط منفصل ويرفع النتيجة لشيدر البحر. `spray.gdshader` يرسم الرذاذ.
- حُذف: `BoatSplash.gd`، `wake.gdshader`، `splash_foam/spray/wave.gdshader`. `assets/sea/foam_bubbles.bin` لم يعد مستخدمًا.
- `world/ocean.gdshaderinc`: رغوة إجرائية لكل بكسل، وقمم موج محسوبة حيًا بدل المخبوزة.
- `world/SeaReflection.gd`: انعكاس مستوي حي (مطفأ على الجودة المنخفضة، ويتراجع عند هبوط الإطارات).
- غير متزامن أونلاين (القارب نفسه غير متزامن). لم يُجرّب في Godot.
