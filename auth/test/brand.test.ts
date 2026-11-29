import { describe, expect, it } from "vitest";
import { codeIn, kit, memoryService } from "./memory.ts";

describe("brand", () => {
  it("names the account Lazy unless told otherwise", async () => {
    const rig = memoryService();
    await rig.service.signup("ada@example.com");
    await rig.flush();
    expect(rig.mail[0].subject).toBe(`Your Lazy code: ${codeIn(rig.mail[0])}`);
  });

  it("uses the given name in every mail", async () => {
    const rig = memoryService({ brand: "Judge" });
    await rig.service.signup("ada@example.com");
    await rig.flush();
    const [m] = rig.mail;
    expect(m.subject).toBe(`Your Judge code: ${codeIn(m)}`);
    expect(m.text).toContain("Your Judge code is");
    expect(rig.mail.map((x) => x.subject + x.text).join(" ")).not.toContain("Lazy");
  });
});

const LOGIN = { app: "lazysend", device: "a".repeat(32), label: "phone" };
const OTHER = { ...LOGIN, device: "b".repeat(32) };
const PASSWORD = "correct horse battery";
const sha = async (t: string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(t))), (b) => b.toString(16).padStart(2, "0")).join("");

describe("brand in every mail", () => {
  it("is the one name in each kind of mail the service sends", async () => {
    const rig = memoryService({ brand: "Judge" });
    const { service, mail } = rig;
    const lastTo = (to: string) => mail.filter((m) => m.to === to).at(-1)!;
    const header = (r: { token?: string }) => `Bearer ${r.token}`;
    const text = () => mail.map((m) => `${m.subject}\n${m.text}`).join("\n");

    // sign-up, sign-up again for an address that has an account, sign-in code
    await service.signup("ada@example.com");
    await rig.flush();
    const made = await service.confirm("ada@example.com", codeIn(lastTo("ada@example.com")), PASSWORD, LOGIN);
    if (!made.ok) throw new Error("sign-up");
    await service.signup("ada@example.com");
    await service.code("ada@example.com");
    await rig.flush();

    // password changed, then an email change: both mailboxes' codes and both notices
    const s = (await service.session(header(made)))!;
    expect(await service.setPassword(s, "another long password", PASSWORD)).toBe("ok");
    const again = await service.signinPassword("ada@example.com", "another long password", OTHER);
    if (!again.ok) throw new Error("sign-in");
    const s2 = (await service.session(header(again)))!;
    rig.clock.now += 3_600_000;
    expect(await service.changeEmail(s2, "grace@example.com", "another long password")).toBe("sent");
    await rig.flush();
    expect(await service.confirmEmail(s2, "grace@example.com", codeIn(lastTo("grace@example.com")), "x", codeIn(lastTo("ada@example.com")))).toBe("ok");

    // an account with no password: the first-password code, and linking Apple to an existing account
    const now = Math.floor(rig.clock.now / 1000);
    const apple = async (email: string, sub: string) => {
      const raw = (await service.nonce())!;
      const idToken = await kit.sign({ iss: "https://appleid.apple.com", aud: "com.lazyscan.lazyscan", sub, email, email_verified: "true", nonce: await sha(raw), iat: now, exp: now + 600 });
      return service.social("apple", idToken, raw, LOGIN);
    };
    const viaApple = await apple("hopper@example.com", "apple-1");
    if (!viaApple.ok) throw new Error("apple");
    const s3 = (await service.session(header(viaApple)))!;
    expect(await service.passwordCode(s3)).toBe("sent");
    await service.signup("linus@example.com");
    await rig.flush();
    const linus = await service.confirm("linus@example.com", codeIn(lastTo("linus@example.com")), PASSWORD, LOGIN);
    expect(linus.ok).toBe(true);
    expect(await apple("linus@example.com", "apple-2")).toEqual({ ok: false, why: "link-code" });
    await rig.flush();
    const linked = await service.confirmLink("linus@example.com", codeIn(lastTo("linus@example.com")), LOGIN);
    expect(linked.ok).toBe(true);
    await rig.flush();

    const kinds = new Set(mail.map((m) => m.text.replace(/\d{6}/g, "N").replace(/[a-z]+@example\.com/g, "A")));
    expect(kinds.size).toBeGreaterThanOrEqual(9);
    for (const m of mail) {
      expect(`${m.subject}\n${m.text}`, m.subject).toContain("Judge");
      expect(`${m.subject}\n${m.text}`, m.subject).not.toContain("Lazy");
    }
    expect(text()).not.toMatch(/Your {2}/);
  });

  it("refuses an empty, long or control-character name", async () => {
    for (const brand of ["", "  ", "x".repeat(41), "Ju\ndge", "Ju\u0000dge"]) {
      const rig = memoryService({ brand });
      await expect(rig.service.signup("ada@example.com"), JSON.stringify(brand)).rejects.toThrow(/brand/);
      expect(rig.budget.calls, "no mail was charged").toBe(0);
      expect(rig.mail).toHaveLength(0);
    }
    const ok = memoryService({ brand: "x".repeat(40) });
    expect(await ok.service.signup("ada@example.com")).toBe("sent");
  });
});

describe("delete order", () => {
  it("leaves an Apple-only account reachable when an app cannot erase, so a second delete works", async () => {
    let failing = true;
    const rig = memoryService({ data: { alazy: { erase: async () => { if (failing) throw new Error("down"); return { gone: true }; }, export: async () => ({}) } } });
    const now = Math.floor(rig.clock.now / 1000);
    const apple = async () => {
      const raw = (await rig.service.nonce())!;
      const idToken = await kit.sign({ iss: "https://appleid.apple.com", aud: "com.lazyscan.lazyscan", sub: "apple-only", email: "ada@example.com", email_verified: "true", nonce: await sha(raw), iat: now, exp: now + 600 });
      return rig.service.social("apple", idToken, raw, LOGIN);
    };
    const first = await apple();
    if (!first.ok) throw new Error("apple");
    const s = (await rig.service.session(`Bearer ${first.token}`))!;
    await expect(rig.service.delete(s)).rejects.toThrow("down");
    // The failed attempt already ended the session, so the person signs in again.
    expect(await rig.service.session(`Bearer ${first.token}`)).toBeUndefined();
    const again = await apple();
    if (!again.ok) throw new Error("sign-in after the failure");
    failing = false;
    expect((await rig.service.session(`Bearer ${again.token}`))!.account).toBe(s.account);
    const s2 = (await rig.service.session(`Bearer ${again.token}`))!;
    expect(await rig.service.delete(s2)).toMatchObject({ ok: true, deleted: { apps: { alazy: { gone: true } } } });
    expect(await rig.service.session(`Bearer ${again.token}`)).toBeUndefined();
  });
});
