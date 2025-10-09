from __future__ import annotations
import os
import time
import asyncio
import json
import re
import traceback
from typing import Optional, List

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel
import httpx
try:
	import ollama  # Librería Python oficial (cuando está disponible)
	HAVE_OLLAMA_LIB = True
except Exception:
	HAVE_OLLAMA_LIB = False

OLLAMA_URL = os.getenv("OLLAMA_URL", "http://127.0.0.1:11434")
MODEL = os.getenv("OLLAMA_MODEL", "gemma2:2b")

# Configuración simplificada para streaming instantáneo
OLLAMA_URL = "http://localhost:11434"  # URL base para API de generate
DEFAULT_MODEL = "llama3.2:1b"  # TODO: Obtener desde settings del usuario

# Configuración de streaming (sin variables de entorno)
MAX_CHARS = 0  # Sin límite por defecto
INACTIVITY_TIMEOUT = 30.0  # segundos
SIMULATE = False  # Sin simulación por defecto
SIM_TEXT = "Esta es una respuesta simulada para testing."

# Modo de tokenización fijo para streaming instantáneo
TOKEN_MODE = "raw"  # raw para máxima velocidad
FRAME_MODE = "delta_text"  # Solo texto delta, sin metadatos

# Define models BEFORE route decorators referencing them
class OptimizeRequest(BaseModel):
	text: str
	system_prompt: str
	model: Optional[str] = None

class OptimizeResponse(BaseModel):
	success: bool
	optimized_text: Optional[str]
	model: str
	processing_time: float
	source: str
	pulled: bool = False
	error: Optional[str] = None

class HealthResponse(BaseModel):
	status: str
	ollama_connected: bool
	ollama_url: str
	available_models: List[str]
	model_sizes: dict[str, int] = {}
	recommended: List[str] = []

class ModelActionRequest(BaseModel):
	model: str

class ModelActionResponse(BaseModel):
	success: bool
	model: str
	action: str
	detail: Optional[str] = None

# Instantiate FastAPI
app = FastAPI(title="OptiPrompt Backend", version="0.1.0")

# WebSocket import eliminado: ya no ofrecemos streaming incremental

# Debug route list endpoint (kept for diagnostics)
@app.get("/api/routes")
async def list_routes():
    out = []
    for r in app.router.routes:
        if hasattr(r, 'path'):
            out.append({"path": getattr(r,'path',''), "methods": sorted(list(getattr(r,'methods', [])))})
    return {"routes": out}

# In-memory tracking for pull progress
PULL_PROGRESS: dict[str, dict] = {}
SYNTH_MIN_DURATION = 3.5  # seconds for synthetic progress ramp if no byte metrics
SYNTH_STEPS = [0.05, 0.12, 0.18, 0.27, 0.38, 0.52, 0.66, 0.78, 0.87, 0.93]  # monotonic curve; final jump to success=1.0
PULL_LOCK = asyncio.Lock()

@app.on_event("startup")
async def _print_routes():
	# Logging de rutas disponibles para depurar 404 en entorno de usuario
	try:
		print("[OptiPrompt][Backend] Rutas registradas:")
		for r in app.router.routes:
			if hasattr(r, 'path'):
				methods = getattr(r, 'methods', set())
				print(f"  - {getattr(r,'path', '')} {','.join(sorted(methods))}")
	except Exception as e:
		print(f"[OptiPrompt][Backend] Error listando rutas: {e}")

## (Models moved to top before app creation)

async def ollama_list_models() -> List[str]:
	try:
		async with httpx.AsyncClient(timeout=2.5) as client:
			r = await client.get(f"{OLLAMA_URL}/api/tags")
		if r.status_code != 200:
			return []
		data = r.json()
		return [m.get("name") for m in data.get("models", []) if m.get("name")]
	except Exception:
		return []

def _build_generate_payload(model: str, user_prompt: str, stream: bool):
	# Allow tuning via env
	max_predict = int(os.getenv("OPTIPROMPT_NUM_PREDICT", "256"))  # clamp output size for speed
	temperature = float(os.getenv("OPTIPROMPT_TEMPERATURE", "0.2"))
	return {
		"model": model,
		"prompt": user_prompt,
		"stream": stream,
		"options": {
			"num_predict": max_predict,
			"temperature": temperature,
		}
	}

def _sanitize_output(txt: str) -> str:
	# Remove markdown bullets, bold markers, excessive blank lines
	lines = []
	for raw in txt.splitlines():
		ln = raw.strip()
		if ln.startswith(('* ', '- ', '+ ')):
			ln = ln[2:]
		# numbered list
		if len(ln) > 2 and ln[0].isdigit() and ln[1] == '.' and ln[2:3] == ' ':
			ln = ln.split(' ', 1)[1] if ' ' in ln else ln
		ln = ln.replace('**', '')
		lines.append(ln)
	cleaned = '\n'.join([l for l in lines if l])
	return cleaned.strip()

def log(msg: str):
    print(f"[WSPOC] {msg}")

def segment_delta(delta: str):
    """Segmentación simplificada para streaming instantáneo."""
    if not delta:
        return []
    # Modo raw para máxima velocidad - sin segmentación adicional
    return [delta]

async def ollama_generate(prompt: str, system_prompt: str, model: str) -> str:
	t0 = time.perf_counter()
	# Concatenar system prompt con el prompt del usuario
	if system_prompt:
		full_prompt = f"{system_prompt}\n\n{prompt}"
	else:
		full_prompt = prompt
	payload = _build_generate_payload(model, full_prompt, stream=False)
	async with httpx.AsyncClient(timeout=60.0) as client:
		r = await client.post(f"{OLLAMA_URL}/api/generate", json=payload)
	if r.status_code != 200:
		raise HTTPException(status_code=502, detail=f"Ollama error {r.status_code}")
	data = r.json()
	raw = (data.get("response") or "").strip()
	cleaned = _sanitize_output(raw)
	dt = time.perf_counter() - t0
	print(f"[ollama_generate] model={model} tokens_est={len(raw.split())} dt={dt:.2f}s")
	return cleaned

async def ollama_show(model: str) -> int | None:
	try:
		async with httpx.AsyncClient(timeout=5.0) as client:
			r = await client.post(f"{OLLAMA_URL}/api/show", json={"name": model})
		if r.status_code != 200:
			return None
		data = r.json()
		size = data.get("size")
		return size if isinstance(size, int) else None
	except Exception:
		return None

@app.get("/api/health", response_model=HealthResponse)
async def health():
	models = await ollama_list_models()
	connected = len(models) > 0
	size_map: dict[str, int] = {}
	# Curated lightweight / representative list (always include even if not installed)
	curated = [
		"gemma2:2b",
		"llama3.2:1b",
		"llama3.1:8b",
		"mistral:7b",
		"phi3:3.8b"
	]
	recommended: list[str] = [m for m in curated]
	for m in models:
		size = await ollama_show(m)
		if size is not None:
			size_map[m] = size
	return HealthResponse(status="ok", ollama_connected=connected, ollama_url=OLLAMA_URL, available_models=models, model_sizes=size_map, recommended=recommended)

async def ollama_pull(model: str) -> bool:
	try:
		# Non streaming fallback simple pull
		async with httpx.AsyncClient(timeout=600.0) as client:
			r = await client.post(f"{OLLAMA_URL}/api/pull", json={"name": model, "stream": False})
		return r.status_code == 200
	except Exception:
		return False

async def start_pull_stream(model: str):
	# Avoid duplicate workers
	async with PULL_LOCK:
		if model in PULL_PROGRESS and PULL_PROGRESS[model].get("status") not in {"error","success"}:
			return
		PULL_PROGRESS[model] = {"status": "starting", "completed": 0, "total": None, "percent": 0.0, "_synthetic": True, "_start": time.time(), "_last_step": -1}
	async with httpx.AsyncClient(timeout=600.0) as client:
		try:
			resp = await client.post(f"{OLLAMA_URL}/api/pull", json={"name": model, "stream": True})
			if resp.status_code != 200:
				async with PULL_LOCK:
					PULL_PROGRESS[model] = {"status": f"http_{resp.status_code}", "completed": 0, "total": 0, "percent": 0.0}
				return
			# Stream line by line
			async for line in resp.aiter_lines():
				if not line.strip():
					continue
				try:
					data = json.loads(line)
				except Exception:
					continue
				status = data.get("status") or data.get("state") or "downloading"
				completed = data.get("completed") if isinstance(data.get("completed"), int) else None
				total = data.get("total") if isinstance(data.get("total"), int) else None
				percent = None
				if completed is not None and total:
					percent = completed / total if total else None
				# If we received real metrics, disable synthetic ramp
				if completed is not None or total is not None or percent is not None:
					async with PULL_LOCK:
						entry = PULL_PROGRESS.get(model, {})
						if entry.get("_synthetic"):
							entry["_synthetic"] = False
						PULL_PROGRESS[model] = entry
				async with PULL_LOCK:
					entry = PULL_PROGRESS.get(model, {})
					# Always update status/completed/total; only overwrite percent if we have a real number
					entry.update({"status": status, "completed": completed, "total": total})
					if percent is not None:
						entry["percent"] = percent
					PULL_PROGRESS[model] = entry
				if status == "success":
					break
			async with PULL_LOCK:
				entry = PULL_PROGRESS.get(model, {})
				entry["status"] = entry.get("status") or "success"
				if entry["status"] != "success":
					entry["status"] = "success"
				PULL_PROGRESS[model] = entry
		except Exception as e:
			async with PULL_LOCK:
				PULL_PROGRESS[model] = {"status": f"error:{e}", "completed": 0, "total": 0, "percent": 0.0}
	return

async def _maybe_apply_synthetic(model: str, entry: dict) -> dict:
	"""If no real percent and marked synthetic, compute a time-based ramp so UI doesn't jump 0->100."""
	if not entry.get("_synthetic"):
		return entry
	if entry.get("status") == "success":
		# ensure final percent 1.0
		entry["percent"] = 1.0
		return entry
	start = entry.get("_start") or time.time()
	elapsed = time.time() - start
	# If we have real percent now, disable synthetic
	pval = entry.get("percent")
	if isinstance(pval, (int, float)) and pval > 0:
		entry["_synthetic"] = False
		return entry
	# Determine which synthetic step we should be on for early phase
	total_steps = len(SYNTH_STEPS)
	if SYNTH_MIN_DURATION > 0:
		step_float = (elapsed / SYNTH_MIN_DURATION) * total_steps
		if step_float < total_steps:
			idx = int(step_float)
			prev_idx = entry.get("_last_step", -1)
			if idx > prev_idx:
				entry["_last_step"] = idx
				entry["percent"] = SYNTH_STEPS[idx]
		else:
			# Extended long-running synthetic phase: creep from last step (≈0.93) up to 0.97 with slow asymptote.
			base = SYNTH_STEPS[-1]
			extra_elapsed = elapsed - SYNTH_MIN_DURATION
			# 60s half-life style growth
			creep = 0.04 * (1 - (2.718281828459045 ** (-extra_elapsed / 60.0)))  # up to +0.04
			entry["percent"] = min(base + creep, 0.97)
	# Safety clamp (never exceed 0.97 before success)
	pval2 = entry.get("percent")
	if isinstance(pval2, (int, float)) and pval2 > 0.97:
		entry["percent"] = 0.97
	return entry

async def ollama_delete(model: str) -> bool:
	try:
		async with httpx.AsyncClient(timeout=30.0) as client:
			payload = {"name": model}
			# Some httpx versions don't accept 'json=' in delete shortcut; use generic request
			r = await client.request("DELETE", f"{OLLAMA_URL}/api/delete", json=payload)
			if r.status_code == 405:
				# Fallback: some Ollama builds expect POST with /api/delete
				pr = await client.post(f"{OLLAMA_URL}/api/delete", json=payload)
				print(f"[delete][fallback-post] status={pr.status_code} model={model}")
				if pr.status_code == 200:
					return True
				else:
					# Try query variant
					qr = await client.request("DELETE", f"{OLLAMA_URL}/api/delete?name={model}")
					print(f"[delete][fallback-query] status={qr.status_code} model={model}")
					if qr.status_code == 200:
						return True
		if r.status_code != 200:
			body = None
			try:
				body = r.text[:400]
			except Exception:
				pass
			print(f"[delete][warn] status={r.status_code} model={model} body={body}")
			# Attempt a secondary POST (without early 405 trigger) if not yet tried
			try:
				alt = await client.post(f"{OLLAMA_URL}/api/delete", json=payload)
				print(f"[delete][secondary-post] status={alt.status_code} model={model}")
				if alt.status_code == 200:
					return True
			except Exception as ie:
				print(f"[delete][secondary-post][error] {ie}")
			# Last resort: call local ollama CLI if exists
			cli_path = os.environ.get("OLLAMA_CLI", "ollama")
			try:
				proc = await asyncio.create_subprocess_exec(cli_path, "rm", model, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
				_stdout, _stderr = await proc.communicate()
				print(f"[delete][cli] code={proc.returncode} model={model}")
				if proc.returncode == 0:
					return True
			except FileNotFoundError:
				print("[delete][cli] ollama binary not found; skip CLI fallback")
		return r.status_code == 200
	except Exception as e:
		print(f"[delete][error] Exception deleting {model}: {e}")
		return False

@app.post("/api/pull_model", response_model=ModelActionResponse)
async def pull_model(req: ModelActionRequest):
	if not req.model.strip():
		raise HTTPException(status_code=400, detail="Missing model name")
	# Launch streaming background if possible
	async with PULL_LOCK:
		already = req.model in PULL_PROGRESS and PULL_PROGRESS[req.model].get("status") not in {"error","success"}
	if not already:
		asyncio.create_task(start_pull_stream(req.model))
	return ModelActionResponse(success=True, model=req.model, action="pull", detail="started")

@app.get("/api/pull_progress/{model}")
async def pull_progress(model: str):
	async with PULL_LOCK:
		data = PULL_PROGRESS.get(model)
	if not data:
		return {"model": model, "status": "unknown", "percent": None, "completed": None, "total": None}
	# Apply synthetic ramp if applicable
	data = await _maybe_apply_synthetic(model, dict(data))
	# Strip internal keys before returning
	public = {k: v for k, v in data.items() if not k.startswith("_")}
	return {"model": model, **public}

async def _delete_flow(model: str) -> ModelActionResponse:
	before = await ollama_list_models()
	if model not in before:
		return ModelActionResponse(success=True, model=model, action="delete", detail="Already absent")
	ok = await ollama_delete(model)
	if not ok:
		# Double-check: maybe it still disappeared despite non-200
		after = await ollama_list_models()
		if model not in after:
			return ModelActionResponse(success=True, model=model, action="delete", detail="Disappeared despite error code")
		print(f"[delete][fail] Initial delete call failed for {model}")
		return ModelActionResponse(success=False, model=model, action="delete", detail="Delete failed (ollama)")
	# Verification loop with fallback soft-success after attempts
	for attempt in range(10):
		after = await ollama_list_models()
		if model not in after:
			if attempt > 0:
				print(f"[delete][info] {model} removed after {attempt} polls")
			return ModelActionResponse(success=True, model=model, action="delete")
		await asyncio.sleep(0.25)
	# Last resort: treat as soft failure but not crash
	print(f"[delete][error] Verification failed for {model}; returning JSON failure (no exception)")
	return ModelActionResponse(success=False, model=model, action="delete", detail="Delete verification failed")

@app.post("/api/delete_model", response_model=ModelActionResponse)
async def delete_model(req: ModelActionRequest):
	if not req.model.strip():
		raise HTTPException(status_code=400, detail="Missing model name")
	return await _delete_flow(req.model)

@app.delete("/api/delete_model/{model}", response_model=ModelActionResponse)
async def delete_model_path(model: str):
	if not model.strip():
		raise HTTPException(status_code=400, detail="Missing model name")
	return await _delete_flow(model)

@app.delete("/api/delete_model", response_model=ModelActionResponse)
async def delete_model_query(model: str):
	if not model.strip():
		raise HTTPException(status_code=400, detail="Missing model name")
	return await _delete_flow(model)

@app.post("/api/optimize", response_model=OptimizeResponse)
async def optimize(req: OptimizeRequest):
	t0 = time.perf_counter()
	chosen_model = req.model or MODEL
	print(f"[optimize] inicio model={chosen_model} len_text={len(req.text)}")
	try:
		if req.text.strip() == "":
			raise HTTPException(status_code=400, detail="Empty text")
		models = await ollama_list_models()
		pulled = False
		source = "fallback"
		if chosen_model not in models:
			print(f"[optimize] model {chosen_model} no instalado. pulling...")
			pulled = await ollama_pull(chosen_model)
			if pulled:
				models = await ollama_list_models()
		if chosen_model in models:
			print(f"[optimize] generando con ollama model={chosen_model}")
			optimized = await ollama_generate(req.text, req.system_prompt, chosen_model)
			source = "ollama"
		else:
			print(f"[optimize] fallback local (no modelo)")
			optimized = req.text.strip()
			if not optimized.endswith((".", "!", "?")):
				optimized += "."
		dt = time.perf_counter() - t0
		print(f"[optimize] fin ok model={chosen_model} pulled={pulled} source={source} dur={dt:.2f}s len_out={len(optimized)}")
		return OptimizeResponse(success=True, optimized_text=optimized, model=chosen_model, processing_time=dt, source=source, pulled=pulled)
	except HTTPException as he:
		print(f"[optimize][error] http {he.detail}")
		return OptimizeResponse(success=False, optimized_text=None, model=chosen_model, processing_time=time.perf_counter() - t0, source="error", error=str(he.detail))
	except Exception as e:
		print(f"[optimize][error] exception {e}")
		return OptimizeResponse(success=False, optimized_text=None, model=chosen_model, processing_time=time.perf_counter() - t0, source="error", error=str(e))

# Ruta WebSocket eliminada. El backend ahora solo ofrece /api/optimize (REST) para simplificar.

if __name__ == "__main__":
	import uvicorn
	uvicorn.run("app:app", host="0.0.0.0", port=int(os.getenv("PORT", "8080")), reload=False)
