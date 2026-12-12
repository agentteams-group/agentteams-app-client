import React from "react";
import { createRoot } from "react-dom/client";
import { ReactPptxViewer, initWasm } from "@extend-ai/react-pptx";
import "@extend-ai/react-pptx/styles.css";

const root = createRoot(document.getElementById("slides"));

async function open() {
  // A Response selects the in-page parser. WebView intercepts local assets on this page only.
  await initWasm(await fetch("/pptx_wasm_bg.wasm"));
  const source = await (await fetch("/document")).arrayBuffer();
  window.showPage = (page, zoom) => root.render(
    <ReactPptxViewer source={source} slideIndex={page} zoom={zoom || "fit-page"}
      mode="slide" height="100%" showToolbar={false} showThumbnails={false}
      showSlideLabels={false} onLoad={deck => document.title = String(deck.document.slides.length)}
      onError={() => document.title = "error"} />
  );
  window.showPage(0, 0);
}
open().catch(() => document.title = "error");
