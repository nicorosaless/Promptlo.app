from fastapi import FastAPI, WebSocket
import uvicorn
import httpx
import json, os, asyncio, time, traceback

app = FastAPI(title="WS Delta PoC")

OLLAMA_CHAT_URL = os.getenv("OLLAMA_CHAT_URL", "http://localhost:11434/api/chat")
DEFAULT_MODEL = os.getenv("TESTWS_MODEL", "llama3.2")
FORCED_DELAY = float(os.getenv("TESTWS_DELAY", "0"))             # retraso artificial entre envíos de delta
MAX_CHARS = int(os.getenv("TESTWS_MAX_CHARS", "0"))               # si >0 limitar total chars enviados
INACTIVITY_TIMEOUT = float(os.getenv("TESTWS_INACTIVITY", "30"))  # seg sin recibir nuevas líneas antes de abortar
WORD_BY_WORD = os.getenv("TESTWS_WORD_BY_WORD", "0") == "1"      # forzar dividir delta en palabras
SIMULATE = os.getenv("TESTWS_SIMULATE", "0") == "1"              # forzar simulación (no llama a Ollama)
SIM_TEXT = os.getenv("TESTWS_SIM_TEXT", "Esta es una respuesta simulada para demostrar el streaming incremental palabra a palabra con latencia artificial.")
FRAME_MODE = os.getenv("TESTWS_FRAME_MODE", "delta_text")          # delta_text|cumulative_text|json_delta|json_cumulative

def log(msg: str):
    print(f"[WSPOC] {msg}")

@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
    await websocket.accept()
    start = time.perf_counter()
    try:
        data = await websocket.receive_json()
        prompt = (data.get("prompt") or "").strip()
        model = (data.get("model") or DEFAULT_MODEL).strip()
        if not prompt:
            await websocket.send_text("__ERROR__ empty prompt")
            await websocket.close(); return
        log(f"Nueva sesión model={model} len_prompt={len(prompt)}")
        messages = [{"role": "user", "content": prompt}]
        prev_len = 0
        sent_total = 0
        last_activity = time.perf_counter()
        async def format_and_send(seg: str, cumulative: str):
            # FRAME_MODE controla el frame; si es cumulative_text sólo mandamos el acumulado (ignora seg)
            if FRAME_MODE == "delta_text":
                payload = seg
            elif FRAME_MODE == "cumulative_text":
                payload = cumulative  # un único string que crece
            elif FRAME_MODE == "json_delta":
                payload = json.dumps({"delta": seg, "cumulative": cumulative, "cumulative_len": len(cumulative)})
            elif FRAME_MODE == "json_cumulative":
                payload = json.dumps({"text": cumulative, "len": len(cumulative)})
            else:
                payload = seg
            await websocket.send_text(payload)

        async def send_segment(seg: str):
            nonlocal sent_total
            if not seg:
                return
            # Mantener un buffer acumulado local
            nonlocal cumulative_buffer
            cumulative_buffer += seg
            await format_and_send(seg, cumulative_buffer)
            sent_total += len(seg)
            if FORCED_DELAY > 0:
                await asyncio.sleep(FORCED_DELAY)

        async def stream_from_ollama():
            nonlocal prev_len, last_activity, cumulative_buffer
            async with httpx.AsyncClient(timeout=None) as client:
                async with client.stream("POST", OLLAMA_CHAT_URL, json={
                    "model": model,
                    "messages": messages,
                    "stream": True
                }) as response:
                    if response.status_code != 200:
                        raise RuntimeError(f"http_status_{response.status_code}")
                    async for line in response.aiter_lines():
                        if line is None:
                            continue
                        line = line.strip()
                        if not line:
                            if time.perf_counter() - last_activity > INACTIVITY_TIMEOUT:
                                raise TimeoutError("inactivity_timeout")
                            continue
                        try:
                            chunk = json.loads(line)
                        except Exception:
                            log(f"Linea no JSON ignorada: {line[:80]}")
                            continue
                        if chunk.get("done") is True:
                            log("Evento done recibido")
                            break
                        msg = chunk.get("message") or {}
                        content = msg.get("content") or ""
                        if len(content) <= prev_len:
                            continue
                        delta = content[prev_len:]
                        prev_len = len(content)
                        last_activity = time.perf_counter()
                        if MAX_CHARS > 0 and sent_total >= MAX_CHARS:
                            log("MAX_CHARS alcanzado, cortando")
                            break
                        if WORD_BY_WORD:
                            for w in [w for w in delta.split(" ") if w]:
                                seg = w + (" " if not w.endswith(" ") else "")
                                if MAX_CHARS > 0 and (sent_total + len(seg)) > MAX_CHARS:
                                    seg = seg[: MAX_CHARS - sent_total]
                                await send_segment(seg)
                                if MAX_CHARS > 0 and sent_total >= MAX_CHARS:
                                    break
                        else:
                            seg = delta
                            if MAX_CHARS > 0 and (sent_total + len(seg)) > MAX_CHARS:
                                seg = seg[: MAX_CHARS - sent_total]
                            await send_segment(seg)

        async def stream_simulation():
            nonlocal cumulative_buffer
            log(f"Modo simulación activo FRAME_MODE={FRAME_MODE}")
            # Para word-by-word forzamos la misma semántica aunque se use FRAME_MODE cumulative
            base_words = SIM_TEXT.split(" ") if WORD_BY_WORD else [SIM_TEXT]
            for part in base_words:
                seg = part + (" " if WORD_BY_WORD and not part.endswith(" ") else "")
                if MAX_CHARS > 0 and (sent_total + len(seg)) > MAX_CHARS:
                    seg = seg[: MAX_CHARS - sent_total]
                await send_segment(seg)
                if MAX_CHARS > 0 and sent_total >= MAX_CHARS:
                    break
            log("Simulación completada")

        # Selección de fuente
        cumulative_buffer = ""
        if SIMULATE:
            await stream_simulation()
        else:
            try:
                await stream_from_ollama()
            except Exception as e:
                log(f"Fallo streaming real: {e}; usando simulación fallback")
                await stream_simulation()
        elapsed = time.perf_counter() - start
        await websocket.send_text("__END__")
        log(f"Fin streaming sent_total={sent_total} elapsed={elapsed:.2f}s")
    except Exception as e:
        err = f"Exception: {e}"
        log(err)
        log(traceback.format_exc())
        try:
            await websocket.send_text(f"__ERROR__ {e}")
        except Exception:
            pass
    finally:
        await websocket.close()

if __name__ == "__main__":
    port = int(os.getenv("TESTWS_PORT", "8000"))
    log(f"Iniciando servidor en 0.0.0.0:{port} -> {OLLAMA_CHAT_URL} model_default={DEFAULT_MODEL}")
    uvicorn.run(app, host="0.0.0.0", port=port)