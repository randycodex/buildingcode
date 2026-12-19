// Offline reviewer for verified provider data. No network, account access or mail delivery.
import { pathToFileURL } from "node:url";

function utcDay(value) {
  if (!/^\d{4}-\d\d-\d\d$/.test(value) || !Number.isFinite(Date.parse(value)) ||
      new Date(value).toISOString().slice(0, 10) !== value) throw Error("Expected a valid YYYY-MM-DD date");
  return Date.parse(value);
}

export function reminderDrafts(records, today) {
  const now = utcDay(today);
  const seen = new Set();
  const drafts = [];
  for (const row of records) {
    const { ref, provider, renewing, started, lastDelivered, monthlyUSDCents, nextCharge } = row;
    if (!/^[a-z0-9_-]{1,80}$/i.test(ref || "") || seen.has(ref)) throw Error("Invalid or duplicate subscription reference");
    seen.add(ref);
    if (renewing === false) continue;
    if (renewing !== true || !["apple","stripe"].includes(provider) ||
        !Number.isSafeInteger(monthlyUSDCents) || monthlyUSDCents <= 0) throw Error("Verify provider, renewal status and monthly USD cents");
    const start = utcDay(started);
    const previous = lastDelivered ? utcDay(lastDelivered) : start;
    if (previous < start || previous > now || utcDay(nextCharge) < now) throw Error("Verify enrollment, delivery and next charge dates");
    const anniversary = new Date(previous);
    anniversary.setUTCFullYear(anniversary.getUTCFullYear() + 1);
    if (anniversary.getUTCMonth() !== new Date(previous).getUTCMonth()) anniversary.setUTCDate(0);
    // A 30-day operational lead time allows for delivery failures.
    if (anniversary.getTime() - now > 30 * 86400000) continue;
    const method = provider === "apple" ? "open Apple subscriptions at https://apps.apple.com/account/subscriptions" :
      "sign in at https://per.codes/workspace?intent=pro-checkout and choose Manage Subscription";
    drafts.push({ref, provider, anniversary: anniversary.toISOString().slice(0,10),
      subject: "Your Per Codes Pro monthly subscription",
      body: `Per Codes Pro renews automatically each month at $${(monthlyUSDCents / 100).toFixed(2)} plus any applicable tax. Your next charge is scheduled for ${nextCharge}. To stop that charge, ${method} and cancel before renewal. For help, contact support@per.codes.`});
  }
  return drafts;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  let input = "";
  for await (const part of process.stdin) input += part;
  console.log(JSON.stringify(reminderDrafts(JSON.parse(input), new Date().toISOString().slice(0,10)), null, 2));
}
