# خريطة المكتب العقاري

تطبيق Flutter (ويب + أندرويد + ويندوز) لعرض الدور على خريطة المنطقة.
البيانات تُحفظ محلياً على كل جهاز وتتزامن عبر Supabase، وتعمل بدون إنترنت وتزامن لاحقاً.

## 1) إعداد Supabase (مرة واحدة)
1. أنشئ حساباً ومشروعاً مجانياً على https://supabase.com
2. SQL Editor ← New query ← الصق محتوى `supabase_setup.sql` ← Run
3. Authentication ← Users ← Add user ← أنشئ مستخدماً واحداً للمكتب (بريد + كلمة سر) وفعّل Auto Confirm
4. Authentication ← Sign In / Providers ← عطّل **Allow new users to sign up** (حتى لا يسجل أحد غيرك)
5. Project Settings ← API: انسخ **Project URL** و **anon public key** وضعهما في `lib/config.dart`

## 2) النشر
- **الويب:** كل push على `main` ينشر تلقائياً على GitHub Pages.
- **أندرويد وويندوز:** Actions ← Build Android APK and Windows ← Run workflow، ثم نزّل الملفين من Artifacts.
  أو أنشئ Tag مثل `v1.0` فتظهر الملفات في صفحة Releases.

## 3) الاستخدام
سجّل الدخول مرة واحدة بنفس البريد وكلمة السر في كل جهاز.
أي إضافة أو تعديل أو حذف يظهر على باقي الأجهزة خلال ثوانٍ.
أيقونة السحابة أعلى الشاشة تبيّن حالة المزامنة.

## تشغيل محلي
```
flutter create . --platforms=web,android,windows
flutter pub get
flutter run -d chrome
```
