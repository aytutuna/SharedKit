// One address, one spelling: the account is named by this, so lookalike forms must collapse. The
// name before the at-sign must be plain ASCII (after width and case are folded), which every mail
// service takes; the domain may be international and goes out in its ASCII form.
export function normalizeEmail(raw) {
    if (typeof raw !== "string" || raw.length > 320)
        return undefined;
    const s = raw.trim().normalize("NFKC").toLowerCase().normalize("NFKC");
    if (/[\p{C}\p{Z}<>()[\]\\,;:"]/u.test(s))
        return undefined;
    const parts = s.split("@");
    if (parts.length !== 2)
        return undefined;
    const [local, domain] = parts;
    if (local.length === 0 || local.length > 64 || !/^[a-z0-9._%+'!#$&*/=?^`{|}~-]+$/.test(local))
        return undefined;
    if (local.startsWith(".") || local.endsWith(".") || local.includes(".."))
        return undefined;
    if (!/^[\p{L}\p{N}.-]+$/u.test(domain) || !domain.includes("."))
        return undefined;
    let host;
    try {
        host = new URL(`http://${domain}`).hostname;
    }
    catch {
        return undefined;
    }
    const labels = host.split(".");
    if (host.length > 253 || labels.length < 2 || labels.some((l) => !/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/.test(l)) || /^\d+$/.test(labels[labels.length - 1]))
        return undefined;
    return `${local}@${host}`;
}
export class MailNotConfiguredError extends Error {
    name = "MailNotConfiguredError";
}
export class MailFailedError extends Error {
    name = "MailFailedError";
}
// The spelling that decides which account an address belongs to: a plus tag is dropped everywhere,
// and Gmail ignores dots in the name and treats googlemail.com as gmail.com. Mail still goes to the
// address as it was registered.
export function canonicalEmail(address) {
    const at = address.lastIndexOf("@");
    let local = address.slice(0, at).split("+")[0];
    let domain = address.slice(at + 1);
    if (domain === "gmail.com" || domain === "googlemail.com") {
        local = local.replaceAll(".", "");
        domain = "gmail.com";
    }
    return `${local}@${domain}`;
}
