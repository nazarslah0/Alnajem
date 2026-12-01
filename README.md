# خريطة المكتب العقاري

تطبيق Flutter Web لعرض الدور على خريطة المنطقة (بيت / هيكل / أرض) مع التفاصيل والصور والفلترة.
البيانات تُحفظ محلياً في المتصفح (Hive) مع تصدير/استيراد نسخة احتياطية.

## النشر على GitHub Pages
1. ارفع كل محتويات هذا المجلد إلى مستودع جديد على GitHub (الفرع `main`).
2. من المستودع: Settings ← Pages ← Source: **GitHub Actions**.
3. بعد كل push يبني GitHub التطبيق وينشره تلقائياً على:
   `https://USERNAME.github.io/REPO_NAME/`

## التشغيل محلياً
```
flutter create . --platforms=web,android
flutter pub get
flutter run -d chrome
```
