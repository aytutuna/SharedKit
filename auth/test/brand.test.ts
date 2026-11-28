import { describe, expect, it } from "vitest";
import { codeIn, memoryService } from "./memory.ts";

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
