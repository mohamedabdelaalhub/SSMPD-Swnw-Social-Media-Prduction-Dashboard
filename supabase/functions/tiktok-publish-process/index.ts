import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const CRON_SECRET = Deno.env.get("META_PUBLISH_CRON_SECRET");
const admin = createClient(SUPABASE_URL, SERVICE, {
  auth: {
    persistSession: false
  }
});
const BRAND_ENV_SUFFIX = {
  sono: "SWNW",
  dr_dina: "DR_DINA"
};
function credsFor(brand) {
  const envSuffix = BRAND_ENV_SUFFIX[brand] || brand.toUpperCase();
  const key = Deno.env.get(`TIKTOK_CLIENT_KEY_${envSuffix}`);
  const secret = Deno.env.get(`TIKTOK_CLIENT_SECRET_${envSuffix}`);
  if (!key || !secret) return null;
  return {
    key,
    secret
  };
}
const json = (body, status = 200)=>new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8"
    }
  });
async function refreshIfNeeded(account, creds) {
  if (new Date(account.access_token_expires_at).getTime() > Date.now() + 5 * 60 * 1000) return account;
  if (new Date(account.refresh_token_expires_at).getTime() <= Date.now()) throw new Error("انتهت صلاحية ربط TikTok. افصل الحساب وأعد ربطه.");
  const response = await fetch("https://open.tiktokapis.com/v2/oauth/token/", {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded"
    },
    body: new URLSearchParams({
      client_key: creds.key,
      client_secret: creds.secret,
      grant_type: "refresh_token",
      refresh_token: account.refresh_token
    })
  });
  const data = await response.json().catch(()=>({}));
  if (!response.ok || data.error || !data.access_token) throw new Error("تعذر تجديد صلاحية TikTok. أعد ربط الحساب من الداشبورد.");
  const patch = {
    access_token: data.access_token,
    refresh_token: data.refresh_token || account.refresh_token,
    access_token_expires_at: new Date(Date.now() + Number(data.expires_in || 86400) * 1000).toISOString(),
    refresh_token_expires_at: new Date(Date.now() + Number(data.refresh_expires_in || 31536000) * 1000).toISOString(),
    updated_at: new Date().toISOString()
  };
  const { error } = await admin.from("tiktok_accounts").update(patch).eq("brand", account.brand);
  if (error) throw error;
  return {
    ...account,
    ...patch
  };
}
function b64url(bytes) {
  let s = "";
  for (const b of bytes)s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}
function b64json(v) {
  return b64url(new TextEncoder().encode(JSON.stringify(v)));
}
function pemBuffer(pem) {
  const clean = pem.replace(/-----BEGIN PRIVATE KEY-----/g, "").replace(/-----END PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const bin = atob(clean);
  return Uint8Array.from(bin, (c)=>c.charCodeAt(0)).buffer;
}
let googleToken = null;
async function driveToken() {
  if (googleToken && googleToken.expires > Date.now() + 60000) return googleToken.value;
  const raw = Deno.env.get("META_PUBLISH_GOOGLE_SERVICE_ACCOUNT_KEY");
  if (!raw) throw new Error("إعداد Google Drive غير موجود.");
  const sa = JSON.parse(raw), now = Math.floor(Date.now() / 1000), aud = sa.token_uri || "https://oauth2.googleapis.com/token";
  const body = b64json({
    alg: "RS256",
    typ: "JWT"
  }) + "." + b64json({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/drive.readonly",
    aud,
    iat: now,
    exp: now + 3600
  });
  const key = await crypto.subtle.importKey("pkcs8", pemBuffer(sa.private_key), {
    name: "RSASSA-PKCS1-v1_5",
    hash: "SHA-256"
  }, false, [
    "sign"
  ]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(body));
  const assertion = body + "." + b64url(new Uint8Array(sig));
  const res = await fetch(aud, {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded"
    },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion
    })
  });
  const data = await res.json().catch(()=>({}));
  if (!res.ok || !data.access_token) throw new Error("تعذر الوصول لملف الفيديو في Drive.");
  googleToken = {
    value: data.access_token,
    expires: Date.now() + Number(data.expires_in || 3600) * 1000
  };
  return googleToken.value;
}
function driveId(url) {
  const m = /\/file\/d\/([^/?#]+)/.exec(url);
  if (m) return m[1];
  try {
    const u = new URL(url);
    if (u.hostname.endsWith("drive.google.com")) return u.searchParams.get("id");
  } catch  {}
  return null;
}
function mp4DurationSeconds(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const type = new TextEncoder().encode("mvhd");
  for(let i = 4; i + 32 < bytes.length; i++){
    if (bytes[i] !== type[0] || bytes[i + 1] !== type[1] || bytes[i + 2] !== type[2] || bytes[i + 3] !== type[3]) continue;
    const version = bytes[i + 4];
    try {
      const scale = version === 1 ? view.getUint32(i + 24, false) : view.getUint32(i + 16, false);
      const duration = version === 1 ? Number(view.getBigUint64(i + 28, false)) : view.getUint32(i + 20, false);
      if (scale > 0 && duration > 0) return duration / scale;
    } catch  {
      return null;
    }
  }
  return null;
}
async function loadVideo(source) {
  let res;
  const id = driveId(source);
  if (id) res = await fetch("https://www.googleapis.com/drive/v3/files/" + encodeURIComponent(id) + "?alt=media&supportsAllDrives=true", {
    headers: {
      Authorization: "Bearer " + await driveToken()
    }
  });
  else {
    const u = new URL(source), m = /^\/storage\/v1\/object\/authenticated\/(content-designs|video-inputs)\/(.+)$/.exec(u.pathname);
    if (u.origin === new URL(SUPABASE_URL).origin && m) {
      const f = await admin.storage.from(m[1]).download(decodeURIComponent(m[2]));
      if (f.error || !f.data) throw new Error("تعذر تحميل ملف الفيديو من التخزين.");
      res = new Response(f.data, {
        headers: {
          "content-type": f.data.type
        }
      });
    } else res = await fetch(source);
  }
  if (!res.ok) throw new Error("تعذر تحميل ملف الفيديو (HTTP " + res.status + ").");
  const type = (res.headers.get("content-type") || "video/mp4").split(";")[0].trim().toLowerCase();
  if (![
    "video/mp4",
    "video/quicktime",
    "video/webm"
  ].includes(type)) throw new Error("TikTok يحتاج ملف فيديو MP4 أو MOV أو WEBM.");
  const bytes = new Uint8Array(await res.arrayBuffer());
  if (!bytes.length || bytes.length > 512 * 1024 * 1024) throw new Error("حجم الفيديو غير صالح أو أكبر من حد المعالجة.");
  return {
    bytes,
    type
  };
}
// TikTok error codes that mean "this account can't post right now" or "the app isn't audited yet":
// shown to the team in Arabic and never retried automatically.
const TIKTOK_BLOCKING_ERRORS = {
  spam_risk_too_many_posts: "حساب TikTok وصل للحد اليومي للنشر. جرّب بكرة.",
  spam_risk_user_banned_from_posting: "TikTok موقّف النشر على الحساب ده مؤقتًا. افتح تطبيق TikTok وشوف التنبيهات.",
  reached_active_user_cap: "تطبيق الداشبورد وصل لحد المستخدمين اليومي عند TikTok. جرّب بكرة.",
  unaudited_client_can_only_post_to_private_accounts: "تطبيق الداشبورد لسه مستني مراجعة TikTok — قبل المراجعة TikTok بيسمح بالنشر لحسابات مقفولة (Private) بس.",
  privacy_level_option_mismatch: "اختيار الخصوصية مش متاح للحساب ده دلوقتي. اختار الخصوصية تاني من بطاقة النشر."
};
export function tikTokErrorMessage(code, message, status) {
  if (code && TIKTOK_BLOCKING_ERRORS[code]) return TIKTOK_BLOCKING_ERRORS[code];
  if (/integration guidelines|content-sharing-guidelines/i.test(message || "")) return TIKTOK_BLOCKING_ERRORS.unaudited_client_can_only_post_to_private_accounts;
  return message || code || "TikTok API returned HTTP " + status;
}
// TikTok FILE_UPLOAD chunk rules: total_chunk_count = video_size / chunk_size rounded DOWN, the leftover bytes ride
// in the last chunk, and a video under one chunk goes up whole.
export function chunkPlan(size, chunk = 10_000_000) {
  const total = Math.max(1, Math.floor(size / chunk));
  return {
    chunk_size: total === 1 ? size : chunk,
    total_chunk_count: total
  };
}
async function uploadChunks(job, init, bytes, type, plan) {
  if (!init.publish_id || !init.upload_url) throw new Error("TikTok لم يرجع رابط رفع صالحًا.");
  await admin.from("tiktok_publish_jobs").update({
    publish_id: init.publish_id,
    publish_status: "PROCESSING_UPLOAD",
    updated_at: new Date().toISOString()
  }).eq("id", job.id);
  for(let i = 0; i < plan.total_chunk_count; i++){
    const start = i * plan.chunk_size, end = i === plan.total_chunk_count - 1 ? bytes.length : start + plan.chunk_size, part = bytes.slice(start, end);
    const up = await fetch(init.upload_url, {
      method: "PUT",
      headers: {
        "Content-Type": type,
        "Content-Length": String(part.length),
        "Content-Range": `bytes ${start}-${end - 1}/${bytes.length}`
      },
      body: part
    });
    if (!up.ok) throw new Error("فشل رفع جزء الفيديو إلى TikTok (HTTP " + up.status + ").");
  }
  await admin.from("tiktok_publish_jobs").update({
    publish_id: init.publish_id,
    publish_status: "PROCESSING_UPLOAD",
    status: "pending",
    scheduled_at: new Date(Date.now() + 60000).toISOString(),
    updated_at: new Date().toISOString(),
    error_message: null
  }).eq("id", job.id);
}
async function api(path, token, body) {
  const res = await fetch("https://open.tiktokapis.com" + path, {
    method: "POST",
    headers: {
      Authorization: "Bearer " + token,
      "Content-Type": "application/json; charset=UTF-8"
    },
    body: JSON.stringify(body)
  });
  const data = await res.json().catch(()=>({}));
  if (!res.ok || data.error?.code && data.error.code !== "ok") throw new Error(tikTokErrorMessage(String(data.error?.code || ""), String(data.error?.message || ""), res.status));
  return data.data || {};
}
async function processJob(job) {
  try {
    const [{ data: content, error: contentError }, { data: rawAccount, error: accountError }] = await Promise.all([
      admin.from("content_items").select("id,title,body,caption_text,design_file_url,content_format,published_url,published_urls,cover_settings").eq("id", job.content_id).maybeSingle(),
      admin.from("tiktok_accounts").select("*").eq("brand", job.brand).maybeSingle()
    ]);
    if (contentError) throw contentError;
    if (!content || content.content_format !== "video" || !content.design_file_url) throw new Error("النشر التلقائي على TikTok متاح للفيديوهات التي لها ملف معتمد فقط.");
    if (accountError) throw accountError;
    if (!rawAccount) throw new Error("اربط حساب TikTok لصفحة المحتوى من بطاقة النشر.");
    const creds = credsFor(job.brand);
    if (!creds) throw new Error("تطبيق TikTok الخاص بهذه الصفحة مش مضبوط لسه.");
    const mode = job.mode || "direct";
    if (mode !== "direct" && mode !== "inbox") throw new Error("نوع مهمة TikTok غير معروف (" + mode + ").");
    // «مفيش غلاف — مفيش نشر» (owner 2026-12-31). Not for a video TikTok already received (publish_id: only followed up), nor for
    // a draft (inbox): nothing is published there and the owner picks the cover himself in the TikTok app.
    if (mode === "direct" && !job.publish_id && !String((content.cover_settings || {}).cover_image_url || "").trim()) throw new Error("مفيش غلاف — ماتنشرش: ارفع غلاف الفيديو الأول وبعدين اعمل إعادة محاولة.");
    const account = await refreshIfNeeded(rawAccount, creds);
    if (mode === "inbox") {
      // "Send as a draft" (Upload flow, video.upload): the video lands in the owner's TikTok inbox; privacy, caption and
      // cover are chosen in the TikTok app. The content item is never touched — a draft is not a publication.
      if (job.publish_id) {
        const status = await api("/v2/post/publish/status/fetch/", account.access_token, {
          publish_id: job.publish_id
        });
        const state = status.status || status.publish_status || "";
        if (state === "SEND_TO_USER_INBOX" || state === "PUBLISH_COMPLETE") {
          await admin.from("tiktok_publish_jobs").update({
            status: "published",
            publish_status: state,
            published_at: new Date().toISOString(),
            error_message: null,
            updated_at: new Date().toISOString()
          }).eq("id", job.id);
          return;
        }
        if (state === "FAILED") throw new Error(status.fail_reason || status.error_message || "TikTok لم يستلم المسودة.");
        await admin.from("tiktok_publish_jobs").update({
          status: "pending",
          publish_status: state || "PROCESSING_UPLOAD",
          scheduled_at: new Date(Date.now() + 60000).toISOString(),
          updated_at: new Date().toISOString()
        }).eq("id", job.id);
        return;
      }
      const { bytes, type } = await loadVideo(content.design_file_url);
      const plan = chunkPlan(bytes.length);
      const init = await api("/v2/post/publish/inbox/video/init/", account.access_token, {
        source_info: {
          source: "FILE_UPLOAD",
          video_size: bytes.length,
          chunk_size: plan.chunk_size,
          total_chunk_count: plan.total_chunk_count
        }
      });
      await uploadChunks(job, init, bytes, type, plan);
      return;
    }
    if (job.publish_id) {
      // Already sent: only poll the status. A creator_info hiccup (e.g. the daily post cap) must not fail a video that is already posted.
      const creator = await api("/v2/post/publish/creator_info/query/", account.access_token, {}).catch(()=>({}));
      const status = await api("/v2/post/publish/status/fetch/", account.access_token, {
        publish_id: job.publish_id
      });
      const state = status.status || status.publish_status || "";
      if (state === "PUBLISH_COMPLETE") {
        const postIds = Array.isArray(status.publicaly_available_post_id) ? status.publicaly_available_post_id : [];
        const postId = postIds.length ? String(postIds[0]) : null;
        const share = status.share_url || (postId ? "https://www.tiktok.com/@" + (creator.creator_username || rawAccount.username || "") + "/video/" + postId : null);
        const patch = {
          status: "published",
          publish_status: state,
          share_url: share || null,
          post_id: postId,
          published_at: new Date().toISOString(),
          error_message: null,
          updated_at: new Date().toISOString()
        };
        await admin.from("tiktok_publish_jobs").update(patch).eq("id", job.id);
        const urls = Object.assign({}, content.published_urls || {});
        if (share) urls.tiktok = share;
        await admin.from("content_items").update({
          stage: "published",
          published_at: patch.published_at,
          published_url: content.published_url || share || null,
          published_urls: urls
        }).eq("id", content.id);
        return;
      }
      if (state === "FAILED") throw new Error(status.fail_reason || status.error_message || "TikTok لم يكمل نشر الفيديو.");
      await admin.from("tiktok_publish_jobs").update({
        status: "pending",
        publish_status: state || "PROCESSING_UPLOAD",
        scheduled_at: new Date(Date.now() + 60000).toISOString(),
        updated_at: new Date().toISOString()
      }).eq("id", job.id);
      return;
    }
    // Fresh creator_info right before sending anything: the account's options may have changed since the post was scheduled.
    const creator = await api("/v2/post/publish/creator_info/query/", account.access_token, {});
    if (!Array.isArray(creator.privacy_level_options) || !creator.privacy_level_options.includes(job.privacy_level)) throw new Error("اختيار الخصوصية لم يعد متاحًا لهذا الحساب. افتح تفاصيل المادة واختر الخصوصية مرة أخرى.");
    if (!job.music_confirmation) throw new Error("يجب تأكيد موافقة TikTok على استخدام الموسيقى قبل النشر.");
    if (job.branded_content && job.privacy_level === "SELF_ONLY") throw new Error("لا يمكن نشر محتوى الشراكة التجارية بخصوصية خاصة فقط.");
    if (job.commercial_content && !job.your_brand && !job.branded_content) throw new Error("حدد هل الفيديو بيروّج لعلامتنا ولا لعلامة تانية.");
    if (!job.disable_comment && creator.comment_disabled || !job.disable_duet && creator.duet_disabled || !job.disable_stitch && creator.stitch_disabled) throw new Error("إعدادات التفاعل اتقفلت من حساب TikTok. افتح بطاقة النشر واختار التفاعل تاني.");
    const { bytes, type } = await loadVideo(content.design_file_url);
    const duration = mp4DurationSeconds(bytes);
    if (!duration) throw new Error("تعذر قراءة مدة الفيديو. استخدم ملف MP4 أو MOV صالحًا.");
    if (Number(creator.max_video_post_duration_sec) > 0 && duration > Number(creator.max_video_post_duration_sec)) throw new Error("مدة الفيديو (" + Math.ceil(duration) + " ثانية) تتجاوز الحد المسموح لهذا الحساب (" + creator.max_video_post_duration_sec + " ثانية).");
    // The caption the user reviewed and edited in the post screen; old jobs fall back to the content caption.
    const title = String(job.title != null ? job.title : content.caption_text || content.body || content.title || "").slice(0, 2200);
    const plan = chunkPlan(bytes.length);
    const init = await api("/v2/post/publish/video/init/", account.access_token, {
      post_info: {
        title,
        privacy_level: job.privacy_level,
        disable_comment: job.disable_comment,
        disable_duet: job.disable_duet,
        disable_stitch: job.disable_stitch,
        brand_content_toggle: job.branded_content,
        brand_organic_toggle: job.your_brand,
        is_aigc: job.is_aigc === true
      },
      source_info: {
        source: "FILE_UPLOAD",
        video_size: bytes.length,
        chunk_size: plan.chunk_size,
        total_chunk_count: plan.total_chunk_count
      }
    });
    await uploadChunks(job, init, bytes, type, plan);
  } catch (e) {
    const message = e instanceof Error ? e.message : "حدث خطأ أثناء نشر TikTok.";
    const retryable = /rate_limit_exceeded|internal_error|video_pull_failed|fetch failed|network|HTTP 5[0-9]{2}|timed out/i.test(message);
    if (retryable && (job.attempts || 0) < 5) {
      const delay = Math.min(15 * 60_000, 60_000 * Math.pow(2, Math.max(0, (job.attempts || 1) - 1)));
      await admin.from("tiktok_publish_jobs").update({
        status: "pending",
        scheduled_at: new Date(Date.now() + delay).toISOString(),
        error_message: message.slice(0, 1000),
        updated_at: new Date().toISOString()
      }).eq("id", job.id);
    } else {
      await admin.from("tiktok_publish_jobs").update({
        status: "failed",
        error_message: message.slice(0, 1000),
        updated_at: new Date().toISOString()
      }).eq("id", job.id);
    }
  }
}
Deno.serve(async (req)=>{
  if (req.method !== "POST") return json({
    ok: false,
    error: "POST only"
  }, 405);
  if (!CRON_SECRET || req.headers.get("X-Cron-Secret") !== CRON_SECRET) return json({
    ok: false,
    error: "unauthorized"
  }, 401);
  if (!SERVICE) return json({
    ok: false,
    error: "TikTok worker is not configured"
  }, 500);
  const { data: jobs, error } = await admin.rpc("claim_due_tiktok_publish_jobs", {
    p_limit: 3
  });
  if (error) return json({
    ok: false,
    error: error.message
  }, 500);
  for (const job of jobs || [])await processJob(job);
  return json({
    ok: true,
    processed: (jobs || []).length
  });
});
