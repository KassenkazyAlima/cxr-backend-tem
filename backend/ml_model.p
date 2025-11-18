import os
from io import BytesIO
from typing import List

import torch
import torch.nn as nn
from torchvision import models, transforms
from fastapi import FastAPI, File, UploadFile, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from PIL import Image
from dotenv import load_dotenv

# --------- конфиг / метки ----------
load_dotenv()  # читает .env (если есть)
DEFAULT_LABELS = [
    'No Finding', 'Enlarged Cardiomediastinum', 'Cardiomegaly',
    'Lung Opacity', 'Lung Lesion', 'Edema', 'Consolidation', 'Pneumonia',
    'Atelectasis', 'Pneumothorax', 'Pleural Effusion', 'Pleural Other',
    'Fracture', 'Support Devices'
]
WEIGHTS_PATH = os.getenv("CHEXPERT_WEIGHTS", "models/chexpert_densenet121_local.pth")
DEVICE = torch.device("cuda" if torch.cuda.is_available() else "cpu")

# --------- схема ответа ----------
class PredictResponse(BaseModel):
    labels: List[str]
    probs: List[float]
    positive: List[str]

# --------- модель/трансформы ----------
def build_model(num_classes: int):
    m = models.densenet121(weights=None)
    m.classifier = nn.Linear(m.classifier.in_features, num_classes)
    return m

def load_checkpoint(weights_path: str, device: torch.device):
    ckpt = torch.load(weights_path, map_location=device)
    labels = ckpt.get("labels", DEFAULT_LABELS)
    img_size = ckpt.get("img_size", 320)
    state = ckpt.get("model_state", ckpt)
    model = build_model(num_classes=len(labels))
    model.load_state_dict(state, strict=False)
    model.to(device).eval()
    tfm = transforms.Compose([
        transforms.Resize((img_size, img_size)),
        transforms.ToTensor(),
        transforms.Normalize([0.485, 0.456, 0.406],
                             [0.229, 0.224, 0.225]),
    ])
    return model, labels, tfm

MODEL, LABELS, TRANSFORM = load_checkpoint(WEIGHTS_PATH, DEVICE)

# --------- FastAPI ----------
app = FastAPI(title="CheXpert Multi-label API")

# CORS (добавь свои домены)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],            # выстави конкретные домены в проде
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.get("/health")
def health():
    return {"status": "ok", "device": str(DEVICE), "num_labels": len(LABELS)}

@app.post("/predict", response_model=PredictResponse)
async def predict(
    file: UploadFile = File(...),
    threshold: float = Query(0.5, ge=0.0, le=1.0),
):
    try:
        content = await file.read()
        img = Image.open(BytesIO(content)).convert("RGB")
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid image")

    with torch.no_grad():
        x = TRANSFORM(img).unsqueeze(0).to(DEVICE)
        probs = torch.sigmoid(MODEL(x)).squeeze(0).cpu().numpy().tolist()

    positive = [lbl for lbl, p in zip(LABELS, probs) if p >= threshold]
    return PredictResponse(labels=LABELS, probs=probs, positive=positive)
