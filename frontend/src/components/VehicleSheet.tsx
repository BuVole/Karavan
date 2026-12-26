import { useState } from "react";
import type { Vehicle } from "../types";

interface Props {
  vehicle: Vehicle | null;
  strict: boolean;
  onSave: (v: Vehicle | null, strict: boolean) => void;
  onClose: () => void;
}

const TYPES: { value: Vehicle["type"]; label: string }[] = [
  { value: "motorhome", label: "Obytný vůz" },
  { value: "van", label: "Obytná dodávka" },
  { value: "car_trailer", label: "Auto + karavan" },
  { value: "other", label: "Jiné" },
];

function num(s: string): number | undefined {
  const n = parseFloat(s.replace(",", "."));
  return Number.isFinite(n) && n > 0 ? n : undefined;
}

export default function VehicleSheet({ vehicle, strict, onSave, onClose }: Props) {
  const [v, setV] = useState<Vehicle>(vehicle ?? { type: "motorhome" });
  const [s, setS] = useState(strict);
  const field = (key: keyof Vehicle, label: string, unit: string, hint?: string) => (
    <label className="field">
      <span>
        {label} <small>{unit}</small>
      </span>
      <input
        inputMode="decimal"
        defaultValue={v[key] != null ? String(v[key]).replace(".", ",") : ""}
        onChange={(e) => setV({ ...v, [key]: num(e.target.value) })}
        placeholder={hint}
      />
    </label>
  );
  const trailer = v.type === "car_trailer";
  const total = trailer ? (v.length ?? 0) + (v.trailer_length ?? 0) : null;

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <form
        className="sheet"
        role="dialog"
        aria-label="Moje vozidlo"
        onClick={(e) => e.stopPropagation()}
        onSubmit={(e) => {
          e.preventDefault();
          onSave(v, s);
        }}
      >
        <h2>Moje vozidlo</h2>
        <p className="muted">Podle rozměrů schováme místa, kam se nevejdete. Údaje zůstávají jen v tomto zařízení.</p>
        <div className="seg" role="radiogroup">
          {TYPES.map((t) => (
            <button
              type="button"
              key={t.value}
              role="radio"
              aria-checked={v.type === t.value}
              className={v.type === t.value ? "on" : ""}
              onClick={() => setV({ ...v, type: t.value })}
            >
              {t.label}
            </button>
          ))}
        </div>
        <div className="grid2">
          {field("length", trailer ? "Délka auta" : "Délka", "m", trailer ? "4,8" : "7")}
          {trailer && field("trailer_length", "Karavan vč. oje", "m", "5,4")}
          {field("height", "Výška", "m", "2,9")}
          {field("width", "Šířka", "m", "2,3")}
          {field("weight", trailer ? "Hmotnost soupravy" : "Hmotnost", "t", "3,5")}
        </div>
        {trailer && total ? (
          <p className="muted">Celková délka soupravy: {String(Math.round(total * 10) / 10).replace(".", ",")} m</p>
        ) : null}
        <label className="check">
          <input type="checkbox" checked={s} onChange={(e) => setS(e.target.checked)} />
          <span>Jen místa, kam se vejdu<br /><small className="muted">Skryje místa s neznámým limitem. Nechá místa, kde délku odhadujeme z leteckého snímku (označená „vejde se odhadem“). Místa, kam se prokazatelně nevejdete, schováme vždy.</small></span>
        </label>
        <div className="actions">
          <button type="button" className="ghost" onClick={() => onSave(null, false)}>
            Nepoužívat
          </button>
          <button type="submit" className="primary">
            Uložit
          </button>
        </div>
      </form>
    </div>
  );
}
