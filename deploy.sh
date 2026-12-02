#!/usr/bin/env bash
# نشر الدوال الخمس وضبط الأسرار على مشروع Supabase جديد.
# الاستخدام:  ./deploy.sh <project-ref>      (الـref هو الجزء اللي قبل .supabase.co في رابط المشروع)
# محتاج: Supabase CLI  (npm i -g supabase  ثم  supabase login)
set -euo pipefail
REF="${1:?usage: ./deploy.sh <project-ref>}"
for fn in telegram-webhook extract-words tg-file word-image word-audio; do
  echo "== deploying $fn"
  supabase functions deploy "$fn" --project-ref "$REF" --no-verify-jwt
done
read -rsp "TELEGRAM_BOT_TOKEN (التوكن الجديد بعد /revoke): " TG; echo
read -rsp "ANTHROPIC_API_KEY: " AI; echo
supabase secrets set --project-ref "$REF" TELEGRAM_BOT_TOKEN="$TG" ANTHROPIC_API_KEY="$AI"
echo "تم. الخطوة الجاية: حط رابط المشروع والـ publishable key في index.html (سطر SUPABASE_URL / SUPABASE_KEY)."
