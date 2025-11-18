import os
import httpx
from fastapi import APIRouter, UploadFile, File, HTTPException
from starlette.responses import JSONResponse

ML_URL = os.getenv("ML_URL", "http://localhost:8001")
router = APIRouter(prefix="/api/ml", tags=["ml"])

@router.post("/analyze")
async def analyze(file: UploadFile = File(...), threshold: float = 0.5):
    try:
        data = await file.read()
        files = {"file": (file.filename, data, file.content_type or "application/octet-stream")}
        async with httpx.AsyncClient(timeout=60) as cx:
            r = await cx.post(f"{ML_URL}/predict", files=files)
        r.raise_for_status()
        res = r.json()

        labels, probs = res["labels"], res["probs"]
        positives = [labels[i] for i, p in enumerate(probs) if p >= threshold]
        top3_idx = sorted(range(len(probs)), key=lambda i: probs[i], reverse=True)[:3]
        top3 = [{"label": labels[i], "prob": probs[i]} for i in top3_idx]

        return JSONResponse({
            "filename": file.filename,
            "threshold": threshold,
            "top3": top3,
            "positives": positives,
            "all": [{"label": l, "prob": p} for l, p in zip(labels, probs)],
        })
    except Exception as e:
        raise HTTPException(502, f"ML error: {e}")
