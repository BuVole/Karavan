import { useState } from "react";
import { sendLoginEmail, verifyLoginCode } from "../api";

interface Props {
  reason?: string;
  onClose: () => void;
  onDone: () => void;
}

/** Přihlášení e-mailem: pošleme kód (a odkaz). Žádné heslo (zadání 9). */
export default function LoginSheet({ reason, onClose, onDone }: Props) {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [step, setStep] = useState<"email" | "code">("email");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  const send = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setErr(null);
    try {
      await sendLoginEmail(email.trim());
      setStep("code");
    } catch (x) {
      setErr((x as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const verify = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setErr(null);
    try {
      await verifyLoginCode(email.trim(), code);
      onDone();
    } catch (x) {
      setErr((x as Error).message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <div className="sheet" role="dialog" aria-label="Přihlášení" onClick={(e) => e.stopPropagation()}>
        <h2>Přihlášení</h2>
        {reason && <p className="muted">{reason}</p>}
        {step === "email" ? (
          <form onSubmit={send}>
            <label className="field">
              <span>E-mail</span>
              <input
                type="email"
                required
                autoComplete="email"
                inputMode="email"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                placeholder="vas@email.cz"
              />
            </label>
            <p className="muted small">
              Pošleme vám přihlašovací odkaz. Žádné heslo. E-mail použijeme jen k přihlášení, nikde ho nezveřejníme.
            </p>
            {err && <p className="error">{err}</p>}
            <div className="actions">
              <button type="button" className="ghost" onClick={onClose}>Zrušit</button>
              <button type="submit" className="primary" disabled={busy}>{busy ? "Posílám…" : "Poslat odkaz"}</button>
            </div>
          </form>
        ) : (
          <form onSubmit={verify}>
            <p>
              Na <b>{email}</b> jsme poslali e-mail (anglicky, předmět „Your sign-in link“ nebo „Confirm your signup“).
              Klepněte v něm na <b>Sign in</b> – otevře se Stání a budete přihlášení.
            </p>
            <p className="muted small">Odkaz otevřete na stejném zařízení. Platí krátce a jen jednou.</p>
            <label className="field">
              <span>Kód z e-mailu (jen pokud v e-mailu nějaký je)</span>
              <input
                inputMode="numeric"
                autoComplete="one-time-code"
                value={code}
                onChange={(e) => setCode(e.target.value)}
                placeholder="123456"
                maxLength={10}
              />
            </label>
            {err && <p className="error">{err}</p>}
            <div className="actions">
              <button type="button" className="ghost" onClick={() => setStep("email")}>Jiný e-mail</button>
              <button type="submit" className="primary" disabled={busy || code.trim().length < 6}>
                {busy ? "Ověřuji…" : "Přihlásit"}
              </button>
            </div>
            <p className="muted small">E-mail nepřišel? Podívejte se do spamu, nebo to za minutu zkuste znovu.</p>
          </form>
        )}
      </div>
    </div>
  );
}
