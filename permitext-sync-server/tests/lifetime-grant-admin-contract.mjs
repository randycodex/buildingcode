import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";
import {
  LifetimeGrantAdminError,
  exactClerkUserForEmail,
  lifetimeGrantChangeDecision,
  lifetimeGrantEmailHash,
  lifetimeGrantHistoryEmails,
  lookupClerkUserByExactEmail,
  maskedLifetimeGrantEmail,
  normalizedLifetimeGrantEmail,
  revokeClerkLifetimeGrantInvitation,
  sendClerkLifetimeGrantInvitation,
  verifiedClerkUserIdentity
} from "../lifetime-grant-admin.mjs";

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

async function rejectsWithStatus(operation, statusCode, message) {
  try {
    await operation();
  } catch (error) {
    assert(error instanceof LifetimeGrantAdminError, `${message} returned the wrong error type.`);
    assert(error.statusCode === statusCode, `${message} returned status ${error.statusCode}.`);
    return;
  }
  throw new Error(`${message} was accepted.`);
}

function clerkUser(id, email, status = "verified") {
  return {
    id,
    firstName: "Beta",
    lastName: "User",
    primaryEmailAddressId: `email_${id}`,
    emailAddresses: [{
      id: `email_${id}`,
      emailAddress: email,
      verification: { status }
    }],
    createdAt: Date.parse("2026-08-22T12:00:00Z"),
    lastSignInAt: Date.parse("2026-08-22T13:00:00Z")
  };
}

assert(
  normalizedLifetimeGrantEmail("  PERSON@Example.com ") === "person@example.com",
  "Lifetime grant email normalization was not exact and case-insensitive."
);
assert(!normalizedLifetimeGrantEmail("not-an-email"), "An invalid invitation email was accepted.");
assert(
  maskedLifetimeGrantEmail("person@example.com") === "pe***@example.com",
  "Invitation history did not mask the target email."
);
assert(
  lifetimeGrantEmailHash("PERSON@example.com") === lifetimeGrantEmailHash("person@example.com"),
  "Invitation matching did not use a stable normalized email hash."
);

const exactUser = clerkUser("user_exact", "person@example.com");
assert(
  exactClerkUserForEmail([exactUser], "PERSON@example.com").id === "user_exact",
  "The exact verified Clerk identity was not selected."
);
await rejectsWithStatus(
  () => Promise.resolve(exactClerkUserForEmail([
    clerkUser("user_partial", "person+other@example.com")
  ], "person@example.com")),
  404,
  "A partial Clerk email match"
);
await rejectsWithStatus(
  () => Promise.resolve(exactClerkUserForEmail([
    clerkUser("user_unverified", "person@example.com", "unverified")
  ], "person@example.com")),
  404,
  "An unverified Clerk email"
);
await rejectsWithStatus(
  () => Promise.resolve(exactClerkUserForEmail([
    clerkUser("user_one", "person@example.com"),
    clerkUser("user_two", "person@example.com")
  ], "person@example.com")),
  409,
  "An ambiguous Clerk identity"
);

let lookupParams = null;
const lookedUp = await lookupClerkUserByExactEmail("PERSON@example.com", {
  clerkClient: {
    users: {
      async getUserList(params) {
        lookupParams = params;
        return { data: [exactUser], totalCount: 1 };
      }
    }
  }
});
assert(
  lookupParams.emailAddress.length === 1 && lookupParams.emailAddress[0] === "person@example.com",
  "Clerk lookup was not restricted to the normalized exact email."
);
assert(lookedUp.userID === "clerk:user_exact", "Clerk identity did not map to the Permitext account ID.");

const verifiedIdentity = await verifiedClerkUserIdentity("user_exact", {
  clerkClient: { users: { async getUser() { return exactUser; } } }
});
assert(
  verifiedIdentity.primaryEmail === "person@example.com",
  "Verified Clerk sign-in did not expose the primary email for pending invitation activation."
);
assert(
  verifiedIdentity.emails.length === 1 && verifiedIdentity.emails[0] === "person@example.com",
  "Verified Clerk sign-in did not expose every verified email for exact pending-invitation matching."
);

let invitationParams = null;
const sentInvitation = await sendClerkLifetimeGrantInvitation("person@example.com", {
  environment: { CLERK_ACCOUNT_PORTAL_URL: "https://accounts.permitext.com/sign-in" },
  clerkClient: {
    invitations: {
      async createInvitation(params) {
        invitationParams = params;
        return { id: "inv_123", status: "pending" };
      }
    }
  }
});
assert(sentInvitation.id === "inv_123", "The Clerk invitation ID was not retained for revocation.");
assert(invitationParams.notify === true, "The Lifetime Pro invitation did not request an email notification.");
assert(invitationParams.ignoreExisting === true, "Existing Clerk identities could not receive the invitation email.");
assert(
  !Object.hasOwn(invitationParams, "redirectUrl"),
  "The invitation overrode Clerk's choice between hosted sign-in and sign-up."
);
assert(
  invitationParams.publicMetadata?.permitextLifetimeProInvitation === true,
  "The invitation email could not distinguish complimentary Lifetime Pro access."
);

let revokedInvitationID = null;
assert(await revokeClerkLifetimeGrantInvitation("inv_123", {
  clerkClient: {
    invitations: {
      async revokeInvitation(id) { revokedInvitationID = id; }
    }
  }
}), "A pending Clerk invitation could not be revoked.");
assert(revokedInvitationID === "inv_123", "The wrong Clerk invitation was revoked.");

assert(lifetimeGrantChangeDecision(null, "grant").allowed, "A Free account could not receive Lifetime Pro.");
assert(
  lifetimeGrantChangeDecision({ source: "lifetimeGrant" }, "revoke").allowed,
  "An active Lifetime Pro grant could not be revoked."
);
for (const source of ["appleSubscription", "webSubscription"]) {
  assert(
    !lifetimeGrantChangeDecision({ source, plan: "pro" }, "grant").allowed,
    `${source} could be overwritten by a Lifetime Pro grant.`
  );
  assert(
    !lifetimeGrantChangeDecision({ source, plan: "pro" }, "revoke").allowed,
    `${source} could be revoked through the Lifetime Pro control.`
  );
}

const legacyGrantEmails = await lifetimeGrantHistoryEmails(
  [
    { emailHash: lifetimeGrantEmailHash("person@example.com"), targetUserID: "clerk:user_exact" },
    { emailHash: lifetimeGrantEmailHash("invite@example.com"), clerkInvitationID: "inv_123" },
    { emailHash: lifetimeGrantEmailHash("archived@example.com"), targetUserID: "clerk:user_deleted" },
    { emailHash: lifetimeGrantEmailHash("known@example.com"), email: "known@example.com" }
  ],
  [{ targetEmailHash: lifetimeGrantEmailHash("original@example.com") }],
  ["original@example.com", "unrelated@example.com"],
  {
    clerkClient: {
      users: { async getUserList() { return { data: [exactUser, clerkUser("user_deleted", "archived@example.com", "unverified")] }; } },
      invitations: {
        async getInvitationList({ query }) {
          assert(query === "inv_123", "The invitation lookup was not scoped to the stored ID.");
          return { data: [{ id: "inv_other", emailAddress: "archived@example.com" }, { id: query, emailAddress: "invite@example.com" }] };
        }
      }
    }
  }
);
for (const email of ["person@example.com", "invite@example.com", "original@example.com", "known@example.com"]) {
  assert(legacyGrantEmails.get(lifetimeGrantEmailHash(email)) === email, `Missing a verified history address for ${email}.`);
}
for (const email of ["unrelated@example.com", "archived@example.com"]) {
  assert(!legacyGrantEmails.has(lifetimeGrantEmailHash(email)), `Disclosed an unmatched or unverified history address for ${email}.`);
}

const [serverSource, consoleHTML, consoleSource] = await Promise.all([
  readFile(new URL("../app.mjs", import.meta.url), "utf8"),
  readFile(new URL("../internal/index.html", import.meta.url), "utf8"),
  readFile(new URL("../internal/app.js", import.meta.url), "utf8")
]);
for (const route of ["data", "lookup", "invite", "revoke"]) {
  assert(
    serverSource.includes(`internal/lifetime-grants/${route}`),
    `The owner console is missing the ${route} Lifetime Pro route.`
  );
}
assert(
  serverSource.includes("await authenticatedInternalBody(request, response)"),
  "Lifetime Pro console routes are not protected by owner session authentication."
);
assert(
  serverSource.includes('deletePersistedEntitlement(targetUserID, { source: "lifetimeGrant" })'),
  "Lifetime Pro revocation is not source-scoped."
);
assert(
  serverSource.includes("activatePendingLifetimeGrantForAccount") &&
    serverSource.includes('performedBy: "verified-clerk-sign-in"') &&
    serverSource.includes("account?.verifiedEmails"),
  "Pending Lifetime Pro invitations do not activate through verified sign-in."
);
assert(
  consoleHTML.includes('data-tab="lifetime-grants"') &&
    consoleSource.includes("Type ${state.email} to confirm this action") &&
    consoleSource.includes("Revoke Lifetime Pro"),
  "The owner console is missing invitation confirmation or revocation controls."
);
assert(
  !consoleSource.includes("PERMITEXT_SYNC_ADMIN_TOKEN") &&
    !consoleSource.includes("PERMITEXT_SYNC_GRANT_ADMIN_TOKEN"),
  "The browser console references a server grant secret."
);

const resultRenderer = consoleSource.slice(
  consoleSource.indexOf("function renderLifetimeGrantResult("),
  consoleSource.indexOf("\nfunction renderLifetimeGrantActivity(")
);
const fixtureEmail = "lifetime-review@example.test";

function renderGrantFixture({ entitlement = null, invitation = null }) {
  const changes = [];
  const nodes = [];
  function element(tag, { text = "" } = {}) {
    const node = {
      tag, text, value: "", disabled: false, events: {},
      setAttribute() {}, append() {},
      addEventListener(type, handler) { this.events[type] = handler; }
    };
    nodes.push(node);
    return node;
  }
  runInNewContext(`${resultRenderer}\nrenderLifetimeGrantResult(section);`, {
    section: element("section"),
    element,
    lifetimeGrantLookup: { email: fixtureEmail, entitlement, invitation },
    lifetimeGrantStateCopy: () => "Fixture grant state",
    changeLifetimeGrant: async (action, values) => changes.push({ action, ...values })
  });
  const find = tag => nodes.find(node => node.tag === tag);
  return { changes, action: find("details"), summary: find("summary"), form: find("form"), input: find("input"), submit: find("button") };
}

const activeGrant = renderGrantFixture({ entitlement: { source: "lifetimeGrant" } });
assert(activeGrant.summary?.text === "Revoke Lifetime Pro", "An active grant needs a visible revoke action before entering the confirmation email.");
assert(activeGrant.submit.disabled, "Revocation is enabled without an exact email confirmation.");
activeGrant.input.value = "someone-else@example.test";
activeGrant.input.events.input();
await activeGrant.form.events.submit({ preventDefault() {} });
assert(activeGrant.changes.length === 0, "An incorrect email confirmation submitted revocation.");
activeGrant.input.value = fixtureEmail.toUpperCase();
activeGrant.input.events.input();
assert(!activeGrant.submit.disabled, "The exact email with different capitalization should enable revocation.");
await activeGrant.form.events.submit({ preventDefault() {} });
assert(
  activeGrant.changes.length === 1 && activeGrant.changes[0].action === "revoke" && activeGrant.changes[0].email === fixtureEmail,
  "The revocation did not target the account shown in the console."
);
assert(renderGrantFixture({ invitation: { status: "pending" } }).summary?.text === "Cancel Lifetime Pro invitation",
  "A pending invitation should offer cancellation.");
assert(!renderGrantFixture({ entitlement: { source: "webSubscription" } }).form,
  "A paid subscription should not offer lifetime grant changes.");
assert(renderGrantFixture({}).summary?.text === "Invite to Lifetime Pro", "Free accounts should still be eligible for invitations.");

const rowRenderer = consoleSource.slice(
  consoleSource.indexOf("function renderLifetimeGrantRowAction("),
  consoleSource.indexOf("\nfunction renderLifetimeGrants(")
);
const fixtureInvitations = [
  { id: "lgi_active", email: fixtureEmail, status: "active", emailHash: lifetimeGrantEmailHash(fixtureEmail), updatedAt: "2026-12-03T00:00:00.000Z" },
  { id: "lgi_pending", emailMasked: "pe***@example.test", status: "pending" },
  { id: "lgi_revoked", email: "revoked@example.test", status: "revoked" }
];
const rowNodes = [];
const rowChanges = [];
const questions = [];
let approve = false;
function rowElement(tag, options = {}) {
  const node = {
    tag, ...options, events: {}, setAttribute() {}, append() {},
    addEventListener(type, handler) { this.events[type] = handler; }
  };
  rowNodes.push(node);
  return node;
}
runInNewContext(`${rowRenderer}\nrenderLifetimeGrantActivity(section);`, {
  section: rowElement("section"),
  element: rowElement,
  lifetimeGrantData: { invitations: fixtureInvitations, audit: [] },
  formattedConsoleDate: () => "Fixture date",
  window: { confirm(question) { questions.push(question); return approve; } },
  changeLifetimeGrant: async (action, values) => rowChanges.push({ action, ...values })
});
const rowButtons = rowNodes.filter((node) => node.tag === "button");
assert(rowButtons.length === 2, "Only active and pending grant rows should offer actions.");
assert(rowButtons[0].text === "Revoke" && rowButtons[1].text === "Cancel invitation",
  "Grant rows are missing the direct revoke or cancel actions.");
assert(rowNodes.some((node) => node.tag === "strong" && node.text === fixtureEmail), "The full grant email is missing.");
assert(!rowNodes.some((node) => node.tag === "input"), "Revoking a listed grant should not require an email input.");
await rowButtons[0].events.click();
assert(rowChanges.length === 0 && questions[0].includes(fixtureEmail), "Cancellation did not stop the selected grant action.");
approve = true;
await rowButtons[0].events.click();
assert(
  rowChanges[0]?.action === "revoke" && rowChanges[0]?.invitationID === fixtureInvitations[0].id &&
  rowChanges[0]?.invitationUpdatedAt === fixtureInvitations[0].updatedAt &&
  rowChanges[0]?.emailHash === fixtureInvitations[0].emailHash,
  "The row action did not target the selected grant record and version."
);

console.log("Lifetime Pro invitation and revocation contract passed.");
