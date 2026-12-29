# city_assets — أصول محرر المدينة

ضع ملفك (GLB أو GLTF أو TSCN) في مجلد تصنيفه، فيظهر في المحرر: مشروع المدينة ← الأصول.
أي مجلد جديد هنا يصير تصنيفاً جديداً. `textures` للصور (PNG / JPG / WEBP).

بعد نسخ ملفات جديدة: افتح المشروع في Godot ليستوردها، ثم ابنِ اللعبة.
بعد التصدير: زر «إضافة من الجهاز» ينسخ GLB إلى `user://city_assets/`.

## ملف الإعداد (اختياري، بنفس اسم الأصل وامتداد .json)

مثال `lights/my_lamp.json`:

```json
{"name": "عمودي", "height": 6, "collision": "trunk", "night_light": true, "distance": 250}
```

| المفتاح | المعنى |
|---|---|
| name | الاسم المعروض |
| height أو length أو scale | المقاس: ارتفاع بالمتر، أو أطول ضلع أفقي، أو معامل تكبير |
| collision | box أو mesh أو trunk أو none أو [عرض، ارتفاع، عمق] |
| night_light | true، أو {"height":5,"color":"#ffd9a0","energy":2,"range":14} |
| distance | مسافة الظهور بالمتر (0 بلا حد) |
| node | اسم جزء واحد من ملف يحوي عدة مجسمات |
