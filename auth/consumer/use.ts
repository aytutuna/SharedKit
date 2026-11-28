import { AccountService, hashPassword, normalizeEmail, verifyPassword, type Directory, type Entered, type Mailer, type KeySource } from "@sharedkit/auth";

export async function run(dir: Directory, mailer: Mailer, keys: KeySource, body: Record<string, unknown>): Promise<Entered | boolean> {
  const rec = await hashPassword("correct horse battery", 1);
  if (!(await verifyPassword("correct horse battery", rec)) || !mailer.ready?.()) return false;
  const service = new AccountService(dir, { apps: ["app"], keys, idKey: "k", nonceKey: "n" });
  if (!normalizeEmail(body.email)) return false;
  return service.login(body) ? true : false;
}
