// Transactional e-mail for SmartCode accounts (verification, password reset, security notices).
// Providers: Resend or Brevo (official HTTPS APIs) or any SMTP server. API keys live only in the
// server's environment and never appear in logs or responses.
import nodemailer from "nodemailer";
import { redact } from "./security.js";

export interface MailMessage {
  to: string;
  subject: string;
  html: string;
  text: string;
  /** Category for logs/metrics only (never the content). */
  kind: string;
}

export interface Mailer {
  readonly provider: string;
  send(message: MailMessage): Promise<void>;
}

export class MailError extends Error {}

export interface MailConfig {
  MAIL_PROVIDER: "none" | "resend" | "brevo" | "smtp" | "capture";
  MAIL_API_KEY?: string;
  MAIL_FROM?: string;
  SMTP_URL?: string;
  NODE_ENV: string;
}

function parseFrom(from: string): { name: string; email: string } {
  const m = from.match(/^\s*(.*?)\s*<([^>]+)>\s*$/);
  return m ? { name: m[1]!.replace(/^"|"$/g, ""), email: m[2]! } : { name: "SmartCode", email: from.trim() };
}

async function postJSON(url: string, headers: Record<string, string>, body: unknown, provider: string) {
  const res = await fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json", ...headers },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    const detail = redact((await res.text().catch(() => "")).slice(0, 300));
    throw new MailError(`${provider} rejected the e-mail (HTTP ${res.status}) ${detail}`);
  }
}

export class ResendMailer implements Mailer {
  readonly provider = "resend";
  constructor(private readonly key: string, private readonly from: string) {}
  async send(m: MailMessage) {
    await postJSON("https://api.resend.com/emails", { authorization: `Bearer ${this.key}` },
      { from: this.from, to: [m.to], subject: m.subject, html: m.html, text: m.text }, "Resend");
  }
}

export class BrevoMailer implements Mailer {
  readonly provider = "brevo";
  constructor(private readonly key: string, private readonly from: string) {}
  async send(m: MailMessage) {
    await postJSON("https://api.brevo.com/v3/smtp/email", { "api-key": this.key },
      { sender: parseFrom(this.from), to: [{ email: m.to }], subject: m.subject, htmlContent: m.html, textContent: m.text }, "Brevo");
  }
}

export class SmtpMailer implements Mailer {
  readonly provider = "smtp";
  private readonly transport: ReturnType<typeof nodemailer.createTransport>;
  constructor(url: string, private readonly from: string) {
    this.transport = nodemailer.createTransport(url);
  }
  async send(m: MailMessage) {
    try {
      await this.transport.sendMail({ from: this.from, to: m.to, subject: m.subject, html: m.html, text: m.text });
    } catch (e) {
      throw new MailError(`SMTP: ${redact(e instanceof Error ? e.message : String(e))}`);
    }
  }
}

/** Test-only mailer: keeps messages in memory. Refused outside NODE_ENV=test. */
export class CaptureMailer implements Mailer {
  readonly provider = "capture";
  readonly sent: MailMessage[] = [];
  async send(m: MailMessage) { this.sent.push(m); }
}

/** null = no e-mail configured: verification/reset are reported as unavailable (never faked). */
export function createMailer(c: MailConfig): Mailer | null {
  const from = c.MAIL_FROM ?? "";
  switch (c.MAIL_PROVIDER) {
    case "none": return null;
    case "capture":
      if (c.NODE_ENV !== "test") throw new Error("MAIL_PROVIDER=capture is only allowed in tests");
      return new CaptureMailer();
    case "resend":
    case "brevo":
      if (!c.MAIL_API_KEY) throw new Error(`MAIL_PROVIDER=${c.MAIL_PROVIDER} needs MAIL_API_KEY`);
      if (!from.includes("@")) throw new Error("MAIL_FROM must be a verified sender, e.g. SmartCode <noreply@example.com>");
      return c.MAIL_PROVIDER === "resend" ? new ResendMailer(c.MAIL_API_KEY, from) : new BrevoMailer(c.MAIL_API_KEY, from);
    case "smtp":
      if (!c.SMTP_URL) throw new Error("MAIL_PROVIDER=smtp needs SMTP_URL (smtps://user:pass@host:465)");
      if (!from.includes("@")) throw new Error("MAIL_FROM must be set");
      return new SmtpMailer(c.SMTP_URL, from);
  }
}
