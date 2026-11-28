import { escapeHtml, send, verifyWebhook, type SendResult } from "@sharedkit/mail";

export async function run(key: string | undefined, secret: string | undefined, req: Request): Promise<SendResult | boolean> {
  const ok = await verifyWebhook(await req.clone().text(), req.headers, secret);
  if (!ok) return false;
  const r = await send({ from: "App <app@alazy.app>", to: ["a@b.co"], subject: "Hi", text: "Hi", html: `<p>${escapeHtml("x")}</p>`, idempotencyKey: "k" }, { apiKey: key });
  if (r.status === "sent" && r.duplicate) return r;
  return r;
}
