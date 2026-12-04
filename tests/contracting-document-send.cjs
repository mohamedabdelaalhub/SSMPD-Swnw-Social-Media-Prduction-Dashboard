const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.join(__dirname, '..');
const ui = fs.readFileSync(path.join(root, 'assets/js/contracts/contracting-document-send.js'), 'utf8');
const boot = fs.readFileSync(path.join(root, 'assets/js/contracts/contracting-partnership-runtime-fix.js'), 'utf8');
const edge = fs.readFileSync(path.join(root, 'supabase/functions/contracting-document-send/index.ts'), 'utf8');
const webhook = fs.readFileSync(path.join(root, 'supabase/functions/whatsapp-webhook/index.ts'), 'utf8');
const migration = fs.readFileSync(path.join(root, 'supabase/migrations/20261021_contracting_document_delivery.sql'), 'utf8');

assert.match(boot, /contracting-document-send\.js\?v=[A-Za-z0-9._-]+/, 'partnership runtime must load the current delivery helper');
assert.match(boot, /jspdf\/2\.5\.1\/jspdf\.umd\.min\.js/, 'mobile bootstrap must preload standalone jsPDF');
assert.match(boot, /window\.jspdf\s*&&\s*window\.jspdf\.jsPDF/, 'bootstrap must verify the jsPDF global before normal delivery startup');
assert.ok(boot.indexOf('jp.onload') < boot.indexOf('readyForDelivery();\n    };'), 'delivery helper must be started from the jsPDF load completion path');
assert.doesNotThrow(() => new Function(boot), 'bootstrap must remain valid JavaScript');
assert.match(ui, /إرسال بالبريد \+ PDF/, 'email action must state that PDF is attached');
assert.match(ui, /إرسال واتساب \+ PDF/, 'WhatsApp action must state that PDF is attached');
assert.match(ui, /contracting-document-send/, 'UI must call the authenticated delivery edge function');
assert.match(ui, /SSMPDPartnershipPdf\.prepare/, 'delivery PDF must use the shared partnership renderer');
assert.match(ui, /contracting_agreement_versions/, 'delivery must be based on a saved document version');
assert.match(ui, /آخر نسخة محفوظة/, 'unsaved preview changes must not silently replace the immutable sent version');
assert.match(ui, /navigator\.share/, 'email must have a file-share fallback when no server mail provider is configured');
assert.match(ui, /shareWhatsappFallback/, 'WhatsApp must have a manual PDF fallback outside the service window');
assert.match(ui, /WHATSAPP_WINDOW_EXPIRED/, 'UI must handle a closed WhatsApp 24-hour window explicitly');
assert.match(ui, /وجارٍ تأكيد التسليم/, 'WhatsApp acceptance must not be presented as confirmed delivery');
assert.match(ui, /html2canvas\/1\.4\.1\/html2canvas\.min\.js/, 'delivery must have a standalone html2canvas fallback');
assert.match(ui, /typeof window\.html2canvas===['"]function['"]/, 'delivery must verify html2canvas is callable, not only truthy');
assert.match(ui, /Promise\.resolve\(prep\)\.then\(ensurePdfLibraries\)/, 'PDF rendering must initialize libraries before painting pages');
assert.match(ui, /jspdf\/2\.5\.1\/jspdf\.umd\.min\.js/, 'delivery must explicitly load standalone jsPDF');
assert.match(ui, /function pdfCtor\(\)/, 'delivery must tolerate both jsPDF global shapes');
assert.match(ui, /window\.open\('about:blank','_blank'\)/, 'mobile preview must reserve a tab synchronously');
assert.match(ui, /function errorText\(/, 'delivery must normalize non-Error promise rejections');
assert.doesNotMatch(ui, /showError\(e\.message\)/, 'delivery must never show undefined just because a rejection has no message property');
assert.match(ui, /تعذر إنشاء صفحة PDF رقم/, 'PDF render errors must identify the failing page');
assert.doesNotThrow(() => new Function(ui), 'delivery UI must remain valid JavaScript');

assert.match(edge, /type:\s*"document"/, 'WhatsApp must send a document message, not just text');
assert.match(edge, /\/media`/, 'WhatsApp PDF must be uploaded to Meta media first');
assert.match(edge, /WHATSAPP_WINDOW_MS/, 'WhatsApp delivery must enforce the customer-service window');
assert.match(edge, /recentWhatsappInbound/, 'WhatsApp delivery must check the latest inbound customer message');
assert.match(edge, /WHATSAPP_WINDOW_EXPIRED/, 'closed service windows must return a precise error');
assert.match(edge, /whatsapp_accepted/, 'Meta acceptance must be logged separately from confirmed delivery');
assert.match(edge, /delivery_status:\s*channel === "whatsapp" \? "accepted"/, 'WhatsApp send response must state that delivery is only accepted');
assert.match(edge, /attachments:\s*\[\{ filename, content: pdfBase64 \}\]/, 'email provider must receive the PDF as an attachment');
assert.match(edge, /contracting_agreement_versions/, 'edge function must freeze the sent version');
assert.match(edge, /immutable:\s*true/, 'sent PDF snapshot must be immutable');
assert.match(edge, /contracting_activity_log/, 'successful and failed sends must be auditable');
assert.match(edge, /contract_manager/, 'contracting staff must be authorized explicitly');
assert.match(edge, /assigned_whatsapp_business_accounts/, 'system-user WABA discovery remains available as fallback');
assert.match(edge, /clinic_profile/, 'sender discovery must fall back to the clinic WhatsApp number already stored in dashboard data');
assert.match(edge, /WHATSAPP_PHONE_ID_NOT_FOUND/, 'sender discovery must return a precise configuration error when Meta cannot resolve a sender');

assert.match(webhook, /handleStatus/, 'WhatsApp webhook must process outbound delivery statuses');
assert.match(webhook, /value\?\.statuses/, 'WhatsApp webhook must inspect status callbacks');
assert.match(webhook, /whatsapp_\$\{state\}/, 'delivery statuses must be persisted in contracting activity');
assert.match(webhook, /state === "delivered"/, 'agreement must only be marked sent after delivered status');
assert.match(webhook, /error_details/, 'asynchronous Meta delivery errors must be retained');

assert.match(migration, /contracting-documents/, 'private contracting document bucket must exist');
assert.match(migration, /application\/pdf/, 'bucket must only allow PDFs');
assert.match(migration, /false, 20971520/, 'bucket must stay private with a bounded file size');

console.log('Contracting PDF delivery checks passed');
