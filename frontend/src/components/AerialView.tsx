import { Plane } from "lucide-react";

// Letecký pohled z ortofota ČÚZK (otevřená data, CC BY 4.0) – zobrazuje se, dokud k místu nikdo nepřidal fotky.
const TILE = (z: number, x: number, y: number) =>
  `https://ags.cuzk.gov.cz/arcgis1/rest/services/ORTOFOTO_WM/MapServer/tile/${z}/${y}/${x}`;
const Z = 18;
const SIZE = 256;

export default function AerialView({ lat, lon }: { lat: number; lon: number }) {
  const n = 2 ** Z;
  const fx = ((lon + 180) / 360) * n;
  const r = (lat * Math.PI) / 180;
  const fy = ((1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2) * n;
  const tx = Math.floor(fx);
  const ty = Math.floor(fy);
  // posun tak, aby bod byl uprostřed okna
  const offX = (fx - tx) * SIZE;
  const offY = (fy - ty) * SIZE;
  const tiles: { x: number; y: number; left: number; top: number }[] = [];
  for (let dy = -1; dy <= 1; dy++)
    for (let dx = -2; dx <= 2; dx++)
      tiles.push({ x: tx + dx, y: ty + dy, left: dx * SIZE - offX, top: dy * SIZE - offY });
  return (
    <section>
      <h3><Plane size={18} /> Letecký pohled</h3>
      <a className="aerial" href={`https://mapy.com/fnc/v1/showmap?center=${lon},${lat}&zoom=18&mapset=aerial&marker=true`}
        target="_blank" rel="noopener" aria-label="Otevřít letecký snímek ve větší mapě">
        <div className="aerial-tiles">
          {tiles.map((t) => (
            <img key={`${t.x}-${t.y}`} src={TILE(Z, t.x, t.y)} alt="" loading="lazy" draggable={false}
              style={{ left: `calc(50% + ${t.left}px)`, top: `calc(50% + ${t.top}px)` }} />
          ))}
        </div>
        <span className="aerial-pin" aria-hidden />
      </a>
      <p className="muted small">Ortofoto © ČÚZK, CC BY 4.0. Snímek může být i několik let starý. Až někdo přidá fotky z místa, uvidíte je tady.</p>
    </section>
  );
}
