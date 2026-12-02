// Revokes a user's Sign in with Apple tokens before their MilkBook account is deleted.
// Apple requires apps that offer Sign in with Apple to do this when an account is deleted.
//
// The app re-authenticates with Apple just before deleting, and sends the fresh authorization code here.
// This function exchanges it for a refresh token and revokes it with Apple's REST API.
// POST {"check": true} only confirms the secrets are set and the key loads (nothing is sent to Apple).
//
// Secrets (Supabase → Edge Functions → Secrets):
//   APPLE_TEAM_ID      10-character Team ID
//   APPLE_KEY_ID       Key ID of a "Sign in with Apple" key (.p8)
//   APPLE_PRIVATE_KEY  contents of the .p8 file (with or without the BEGIN/END lines)
//   APPLE_CLIENT_IDS   comma-separated allowed client IDs, e.g. "com.sumitwagh.MilkBook,com.sumitwagh.MilkBook.web"
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

/** Accepts the .p8 contents with or without the BEGIN/END lines, and with real or escaped line breaks. */
function normalizePem(raw?: string): string | undefined {
  if (!raw) return undefined;
  const body = raw
    .replace(/\\n/g, "\n")
    .replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  if (!body) return undefined;
  const lines = body.match(/.{1,64}/g) ?? [];
  return `-----BEGIN PRIVATE KEY-----\n${lines.join("\n")}\n-----END PRIVATE KEY-----`;
}

async function clientSecretFor(teamId: string, keyId: string, privateKey: string, clientId: string) {
  const key = await importPKCS8(privateKey, "ES256");
  const now = Math.floor(Date.now() / 1000);
  return await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: keyId })
    .setIssuer(teamId)
    .setIssuedAt(now)
    .setExpirationTime(now + 300)
    .setAudience("https://appleid.apple.com")
    .setSubject(clientId)
    .sign(key);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST" }, 405);

  const teamId = Deno.env.get("APPLE_TEAM_ID");
  const keyId = Deno.env.get("APPLE_KEY_ID");
  const privateKey = normalizePem(Deno.env.get("APPLE_PRIVATE_KEY"));
  const allowed = (Deno.env.get("APPLE_CLIENT_IDS") ?? "").split(",").map((s) => s.trim()).filter(Boolean);
  const missing = [!teamId && "APPLE_TEAM_ID", !keyId && "APPLE_KEY_ID", !privateKey && "APPLE_PRIVATE_KEY", !allowed.length && "APPLE_CLIENT_IDS"].filter(Boolean);

  let body: { code?: string; client_id?: string; check?: boolean };
  try { body = await req.json(); } catch { return json({ error: "Bad request" }, 400); }

  if (body.check) {
    if (missing.length) return json({ configured: false, missing });
    try {
      await clientSecretFor(teamId!, keyId!, privateKey!, allowed[0]);
      return json({ configured: true, keyOk: true });
    } catch (e) {
      return json({ configured: true, keyOk: false, error: String((e as Error).message ?? e) });
    }
  }

  if (missing.length) {
    return json({ revoked: false, configured: false, error: "Apple revocation isn’t configured on the server." }, 200);
  }
  const code = (body.code ?? "").trim();
  const clientId = (body.client_id ?? allowed[0]).trim();
  if (!code || code.length > 1000) return json({ error: "Missing authorization code" }, 400);
  if (!allowed.includes(clientId)) return json({ error: "Unknown client" }, 400);

  try {
    const clientSecret = await clientSecretFor(teamId!, keyId!, privateKey!, clientId);
    const form = (o: Record<string, string>) => new URLSearchParams(o).toString();
    const headers = { "Content-Type": "application/x-www-form-urlencoded" };

    const tokenRes = await fetch("https://appleid.apple.com/auth/token", {
      method: "POST", headers,
      body: form({ client_id: clientId, client_secret: clientSecret, code, grant_type: "authorization_code" }),
    });
    const tokens = await tokenRes.json().catch(() => ({}));
    const token = tokens.refresh_token ?? tokens.access_token;
    if (!tokenRes.ok || !token) {
      return json({ revoked: false, configured: true, error: tokens.error ?? `Apple token error (${tokenRes.status})` }, 200);
    }

    const revokeRes = await fetch("https://appleid.apple.com/auth/revoke", {
      method: "POST", headers,
      body: form({
        client_id: clientId, client_secret: clientSecret, token,
        token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token",
      }),
    });
    return json({ revoked: revokeRes.ok, configured: true, status: revokeRes.status });
  } catch (e) {
    return json({ revoked: false, configured: true, error: String((e as Error).message ?? e) }, 200);
  }
});
