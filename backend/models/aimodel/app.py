import os
import re
import time
from pathlib import Path

import numpy as np

from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from google import genai
from pydantic import BaseModel

# Load environment variables
BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")

API_KEY = os.getenv("GEMINI_API_KEY")
client = genai.Client(api_key=API_KEY, http_options={"timeout": 10000}) if API_KEY else None

app = FastAPI(title="Agricultural RAG Chatbot")

app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:5173",
        "http://localhost:5174",
        "http://localhost:5175",
        "http://localhost:5180",
        "http://127.0.0.1:5173",
        "http://127.0.0.1:5174",
        "http://127.0.0.1:5175",
        "http://127.0.0.1:5180",
    ],
    allow_credentials=False,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["Content-Type"],
)


DOCUMENT_PATH = BASE_DIR / "documents" / "agriculture.txt"
# Model names can change depending on availability and account access.
EMBEDDING_MODEL = "gemini-embedding-001"
CHAT_MODEL = os.getenv("GEMINI_CHAT_MODEL", "gemini-3.1-flash-lite")
# Tried in order when the primary model is overloaded or retired. Override with a
# comma-separated GEMINI_FALLBACK_MODELS if Google retires these names too.
FALLBACK_CHAT_MODELS = [
    m.strip()
    for m in os.getenv("GEMINI_FALLBACK_MODELS", "gemini-3.5-flash-lite,gemini-3.8-flash").split(",")
    if m.strip()
]


def load_documents():
    if not DOCUMENT_PATH.exists():
        raise FileNotFoundError(
            f"Document not found: {DOCUMENT_PATH}"
        )

    text = DOCUMENT_PATH.read_text(encoding="utf-8").strip()

    if not text:
        raise ValueError("agriculture.txt is empty.")

    chunks = [
        paragraph.strip()
        for paragraph in text.split("\n\n")
        if paragraph.strip()
    ]

    return chunks


documents = load_documents()


def create_embeddings(texts):
    if client is None:
        return None
    embeddings = []
    print(f"DEBUG: Embedding {len(texts)} text(s)", flush=True)

    for text in texts:
        print("DEBUG: Starting embedding request", flush=True)
        result = client.models.embed_content(
            model=EMBEDDING_MODEL,
            contents=text,
        )

        print("DEBUG: Embedding request completed", flush=True)
        embeddings.append(result.embeddings[0].values)

    return np.array(embeddings)


# Create embeddings for the document chunks.
document_embeddings = create_embeddings(documents)


def retrieve(question: str):
    tokens = set(re.findall(r"[a-z0-9]{3,}", question.lower()))
    scores = []
    for document in documents:
        words = set(re.findall(r"[a-z0-9]{3,}", document.lower()))
        scores.append(len(tokens & words) / max(len(tokens), 1))
    top_indices = np.argsort(scores)[::-1][:3]
    return [documents[i] for i in top_indices]


class ChatRequest(BaseModel):
    question: str
    context: str = ""


class ChatResponse(BaseModel):
    answer: str
    sources: list[str]


@app.get("/")
def home():
    return {
        "message": "Agricultural RAG Chatbot is running!",
        "documents_loaded": len(documents),
        "provider": "gemini" if client else "local-rag",
    }


@app.post("/chat", response_model=ChatResponse)
def chat(request: ChatRequest):
    question = request.question.strip()

    if not question:
        raise HTTPException(
            status_code=400,
            detail="Question cannot be empty.",
        )
    if len(question) > 2000:
        raise HTTPException(
            status_code=400,
            detail="Question must be 2000 characters or fewer.",
        )

    farm_context = (request.context or "").strip()[:20000]

    try:
        if client and document_embeddings is not None:
            query_embedding = create_embeddings([question])[0]
            denominator = (
                np.linalg.norm(document_embeddings, axis=1)
                * np.linalg.norm(query_embedding)
            )
            similarities = (
                np.dot(document_embeddings, query_embedding)
                / np.maximum(denominator, 1e-10)
            )
            top_indices = np.argsort(similarities)[::-1][:3]
            sources = [documents[i] for i in top_indices]
        else:
            sources = retrieve(question)

        context = "\n\n".join(sources)

        if client:
            prompt = (
                "You are the assistant inside a farm management platform. "
                "The FARM DATA below is the user's own live records and is the "
                "most important input: when the question is about their farm, "
                "their crops, dates, stock, tasks or plots, answer from it and "
                "quote the actual names, dates and numbers. If the farm data "
                "does not contain what was asked (for example a crop they do "
                "not grow), say clearly that it is not in their records, then "
                "give short, practical general guidance from the AGRICULTURAL "
                "CONTEXT or common agronomy knowledge and label it as general "
                "guidance. Never invent records. Use simple language.\n\n"
                f"FARM DATA:\n{farm_context or 'No farm data available.'}\n\n"
                f"AGRICULTURAL CONTEXT:\n{context}\n\n"
                f"Question: {question}"
            )
            response = None
            last_error = None
            for model_name in [CHAT_MODEL, *FALLBACK_CHAT_MODELS]:
                for attempt in range(2):
                    try:
                        response = client.models.generate_content(model=model_name, contents=prompt)
                        break
                    except Exception as model_error:
                        last_error = model_error
                        print(f"ERROR: model {model_name} failed: {model_error}", flush=True)
                        # 503 "high demand" is temporary: retry once before moving on.
                        if "503" in str(model_error) and attempt == 0:
                            time.sleep(2)
                            continue
                        break
                if response is not None:
                    break
            if response is None:
                raise last_error
            answer = response.text or "I couldn't generate an answer."
        else:
            answer = (
                "The AI model is not configured (GEMINI_API_KEY is missing in the "
                "ai service), so I can only show general notes, not answer from "
                "your farm data. Set the key in .env and restart the ai service.\n\n"
                "Closest general note: "
                f"{sources[0] if sources else 'No matching guidance was found.'} "
                "For crop-specific treatment decisions, confirm the recommendation "
                "with a qualified local agronomist."
            )

        if farm_context:
            sources = ["Your farm data (live records from the platform)", *sources]

        return ChatResponse(
            answer=answer,
            sources=sources,
        )

    except Exception as error:
        print(f"ERROR: chat failed: {error!r}", flush=True)
        raise HTTPException(
            status_code=502,
            detail="The agricultural assistant could not complete the request.",
        )
