import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import App from "./App";
import OperatorForm from "./components/OperatorForm";
import "@fontsource-variable/inter";
import "@fontsource-variable/bricolage-grotesque";
import "./styles.css";

const doplnit = new URLSearchParams(location.search).get("doplnit");

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    {doplnit ? <OperatorForm id={doplnit} /> : <App />}
  </StrictMode>,
);
