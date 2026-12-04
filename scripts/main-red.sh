#!/usr/bin/env bash
# The full suite went red on main after a merge (owner 2026-12-04, fast lane: «لو وقعت، يتفتح issue وPR revert
# أوتوماتيك جاهز، ويتبعتلي تنبيه»). Called by the "notify-main-failure" job in .github/workflows/fast-lane.yml.
#
#   SHA=<red main commit> RUN_URL=<failed run> TITLE=<run title> REPO=<owner/name> bash scripts/main-red.sh
#
# 1. a revert branch `revert-main-red-<sha7>` = current main + `git revert <sha>`, and a READY pull request for it
#    (never merged here: a revert removes a change, so owner rule 11 applies; the main chat decides);
# 2. an issue labelled `main-red` with both links. The merge queue checks that label before every merge (docs/FAST-LANE.md).
# Runs once per red commit: an open `main-red` issue that already names <sha7> means nothing more to do.
set -u
: "${SHA:?}" "${REPO:?}"
RUN_URL="${RUN_URL:-}"; TITLE="${TITLE:-}"
short="${SHA:0:7}"
branch="revert-main-red-$short"
subject="$(git log -1 --format=%s "$SHA" 2>/dev/null || echo "$TITLE")"
pr_no="$(printf '%s' "$subject" | grep -oE '\(#[0-9]+\)$' | tr -dc 0-9)"

existing="$(gh api "repos/$REPO/issues?labels=main-red&state=open&per_page=100" --jq ".[] | select(.title | contains(\"$short\")) | .number" 2>/dev/null | head -1)"
if [ -n "$existing" ]; then echo "main-red: issue #$existing already open for $short"; exit 0; fi

# The label the queue looks for (exists after the first time; "already exists" is fine).
gh api "repos/$REPO/labels" -f name=main-red -f color=D0402A \
  -f description="الاختبارات الكاملة حمرا على main: وقّف الدمج لحد ما تتحل" >/dev/null 2>&1 || true

revert_line=""
git fetch -q origin main
git checkout -q -B "$branch" origin/main
parents=$(git rev-list --parents -n 1 "$SHA" | wc -w)
mflag=""; [ "$parents" -gt 2 ] && mflag="-m 1"
if git revert --no-edit $mflag "$SHA"; then
  if git push -q origin "$branch"; then
    body="$(printf '%s\n' \
      "## ليه" \
      "الاختبارات الكاملة (Tests) وقعت على \`main\` بعد الـcommit ده: $subject (\`$short\`)." \
      "الـrun: $RUN_URL" \
      "" \
      "الـPR ده بيرجّع التغيير ده بالظبط (\`git revert $short\`) فوق آخر \`main\`. **جاهز بس، ما اتدمجش.**" \
      "الأحسن تصليح سريع. لو مفيش، الـPR ده هو الرجوع." \
      "" \
      "## اللي اتشال" \
      "كل اللي ضافه \`$short\`${pr_no:+ (#$pr_no)} بيرجع زي ما كان قبله. **قاعدة 11: ممنوع يتدمج من غير أمر صريح من الشات الرئيسي أو المالك.**" \
      "" \
      "> اتعمل أوتوماتيك من \`scripts/main-red.sh\`. PR معمول بـGITHUB_TOKEN مش بيشغّل الـCI لوحده: لو هيتدمج، ادفع أي commit عليه أو اعمله re-run من الشات.")"
    url="$(gh api "repos/$REPO/pulls" -f title="Revert ${pr_no:+#$pr_no }($short): full suite red on main" \
      -f head="$branch" -f base=main -f body="$body" --jq .html_url 2>/dev/null)"
    if [ -n "$url" ]; then revert_line="PR الرجوع جاهز (ما اتدمجش): $url"
    else revert_line="فرع الرجوع جاهز بس الـPR ما اتعملش (صلاحية Actions): https://github.com/$REPO/compare/main...$branch"; fi
  else
    revert_line="الرجوع اتعمل محلي بس الـpush فشل. اعمله يدوي: git revert $short"
  fi
else
  git revert --abort 2>/dev/null || true
  revert_line="الرجوع الأوتوماتيك عمل تعارض مع اللي اتدمج بعده، فما اتعملش. لازم يتعمل يدوي: git revert $short"
fi

ibody="$(printf '%s\n' \
  "الاختبارات الكاملة (Tests) وقعت على main بعد: $subject" \
  "" \
  "- الـrun: $RUN_URL" \
  "- الـcommit: $SHA" \
  "- $revert_line" \
  "" \
  "**طابور الدمج: ممنوع أي دمج سريع طول ما الـissue ده مفتوح (docs/FAST-LANE.md).** المطلوب تصليح فوري، أو دمج PR الرجوع بأمر الشات الرئيسي، أو الرجوع للـrelease اللي قبله من صفحة التحكم. اقفل الـissue لما main يرجع أخضر.")"
num="$(gh api "repos/$REPO/issues" -f title="الاختبارات الكاملة وقعت على main بعد الدمج ($short)" -f body="$ibody" \
  -f 'labels[]=main-red' --jq .number)"
echo "main-red: issue #$num — $revert_line"
