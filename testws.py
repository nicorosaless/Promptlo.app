from fastapi import FastAPI, WebSocket
import uvicorn
import httpx
import json, os, asyncio, time, traceback, re

app = FastAPI(title="WS Delta PoC")

OLLAMA_CHAT_URL = os.getenv("OLLAMA_CHAT_URL", "http://localhost:11434/api/chat")
DEFAULT_MODEL = os.getenv("TESTWS_MODEL", "llama3.2:1b")
FORCED_DELAY = float(os.getenv("TESTWS_DELAY", "0"))             # retraso artificial entre envíos de delta
MAX_CHARS = int(os.getenv("TESTWS_MAX_CHARS", "0"))               # si >0 limitar total chars enviados
INACTIVITY_TIMEOUT = float(os.getenv("TESTWS_INACTIVITY", "30"))  # seg sin recibir nuevas líneas antes de abortar
WORD_BY_WORD = os.getenv("TESTWS_WORD_BY_WORD", "0") == "1"      # retrocompatibilidad (equivale a TOKEN_MODE=word)
SIMULATE = os.getenv("TESTWS_SIMULATE", "0") == "1"              # forzar simulación (no llama a Ollama)
SIM_TEXT = os.getenv("TESTWS_SIM_TEXT", "Esta es una respuesta simulada para demostrar el streaming incremental palabra a palabra con latencia artificial.")
FRAME_MODE = os.getenv("TESTWS_FRAME_MODE", "delta_text")          # delta_text|cumulative_text|json_delta|json_cumulative

# Nuevo: modo de tokenización. Opciones:
#   raw  -> envía cada delta completo (comportamiento original)
#   word -> divide por palabras conservando el espacio posterior
#   char -> carácter a carácter
#   token -> separa espacios, palabras y signos de puntuación como unidades
TOKEN_MODE = os.getenv("TESTWS_TOKEN_MODE", "word" if WORD_BY_WORD else "raw").strip().lower()
VALID_TOKEN_MODES = {"raw", "word", "char", "token"}
if TOKEN_MODE not in VALID_TOKEN_MODES:
    TOKEN_MODE = "raw"

def log(msg: str):
    print(f"[WSPOC] {msg}")

async def direct_ollama_call(prompt: str = "Hola, ¿cómo estás?", model: str = DEFAULT_MODEL):
    """Llama directamente a Ollama y imprime la respuesta completa."""
    messages = [{"role": "user", "content": prompt}]
    full_response = ""
    try:
        async with httpx.AsyncClient(timeout=60.0) as client:
            async with client.stream("POST", OLLAMA_CHAT_URL, json={
                "model": model,
                "messages": messages,
                "stream": True
            }) as response:
                if response.status_code != 200:
                    print(f"Error HTTP {response.status_code}")
                    return
                async for line in response.aiter_lines():
                    if line:
                        line = line.strip()
                        if line:
                            try:
                                chunk = json.loads(line)
                                if chunk.get("done"):
                                    break
                                msg = chunk.get("message", {})
                                content = msg.get("content", "")
                                full_response += content
                                print(content, end="", flush=True)
                            except json.JSONDecodeError:
                                continue
        print("\n--- Fin de respuesta ---")
    except Exception as e:
        print(f"Error llamando a Ollama: {e}")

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
            # IMPORTANTE: el usuario pidió "sin números ni timestamps" => no agregamos ningún metadato
            # Sólo enviamos el texto directamente (delta o acumulado) según FRAME_MODE.
            if FRAME_MODE == "cumulative_text":
                await websocket.send_text(cumulative)
            elif FRAME_MODE == "json_delta":
                await websocket.send_text(json.dumps({"delta": seg}))
            elif FRAME_MODE == "json_cumulative":
                await websocket.send_text(json.dumps({"text": cumulative}))
            else:  # delta_text (default) u otro -> sólo el segmento crudo
                await websocket.send_text(seg)

        async def send_segment(seg: str):
            nonlocal sent_total, cumulative_buffer
            if not seg:
                return
            cumulative_buffer += seg
            await format_and_send(seg, cumulative_buffer)
            sent_total += len(seg)
            if FORCED_DELAY > 0:
                await asyncio.sleep(FORCED_DELAY)

        def segment_delta(delta: str):
            """Divide un delta según TOKEN_MODE devolviendo una lista de segmentos en orden.
            Se preservan los espacios / puntuación según el modo.
            """
            if not delta:
                return []
            if TOKEN_MODE == "raw":
                return [delta]
            if TOKEN_MODE == "word":
                # Palabras con el espacio que les sigue si existe
                return re.findall(r"\S+\s*", delta)
            if TOKEN_MODE == "char":
                return list(delta)
            if TOKEN_MODE == "token":
                # Espacios, luego palabras alfanuméricas, luego cada signo de puntuación separado
                return re.findall(r"\s+|[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9_]+|[^\w\s]", delta)
            return [delta]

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
                        # Segmentar según TOKEN_MODE / retrocompat WORD_BY_WORD
                        for seg in segment_delta(delta):
                            if MAX_CHARS > 0 and (sent_total + len(seg)) > MAX_CHARS:
                                seg = seg[: MAX_CHARS - sent_total]
                            await send_segment(seg)
                            if MAX_CHARS > 0 and sent_total >= MAX_CHARS:
                                break

        async def stream_simulation():
            nonlocal cumulative_buffer
            log(f"Modo simulación activo FRAME_MODE={FRAME_MODE}")
            # Para word-by-word forzamos la misma semántica aunque se use FRAME_MODE cumulative
            for seg in segment_delta(SIM_TEXT):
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
    # Ejecutar llamada directa a Ollama en lugar de iniciar servidor
    prompt = os.getenv("TESTWS_PROMPT", "Explica brevemente qué es la inteligencia artificial")
    model = os.getenv("TESTWS_MODEL", DEFAULT_MODEL)
    log(f"Llamando a Ollama con prompt: {prompt[:50]}... model={model}")
    asyncio.run(direct_ollama_call(prompt, model))