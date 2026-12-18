import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import App from "./App";
import OperatorForm from "./components/OperatorForm";
import AdminPanel from "./components/AdminPanel";
import "@fontsource-variable/inter";
import "@fontsource-variable/bricolage-grotesque";
import "./styles.css";

const q = new URLSearchParams(location.search);
const doplnit = q.get("doplnit");
const admin = q.has("admin");

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    {admin ? <AdminPanel /> : doplnit ? <OperatorForm id={doplnit} /> : <App />}
  </StrictMode>,
);
