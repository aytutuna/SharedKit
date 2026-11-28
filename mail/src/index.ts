// Resend mail for Workers and Node 20+ (fetch and WebCrypto only). The app passes the key in; nothing is read from the environment.
//
//   const r = await send({ from: "App <app@alazy.app>", to: user.email, subject, text, html, idempotencyKey }, { apiKey: env.RESEND_API_KEY });
//   if (r.status === "unavailable") ...retry later; if (r.status === "rejected") ...give up, r.reason says why
//
//   if (!(await verifyWebhook(rawBody, request.headers, env.RESEND_WEBHOOK_SECRET))) return new Response(null, { status: 400 });
//
// Put escapeHtml around every value you put into an html template.
// Apps load the built files in dist, which are committed because installs from git run no build: after changing src, run npm run build and commit dist.

export { send, type Message, type Options, type SendResult } from "./send.ts";
export { verifyWebhook, type WebhookHeaders, type WebhookOptions } from "./webhook.ts";
export { escapeHtml } from "./html.ts";
export { type Address } from "./address.ts";
