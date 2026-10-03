# ============================================================
# KALASETU FASTAPI DOCKERFILE
# ============================================================

FROM python:3.12-slim

# Prevent Python from creating .pyc files
ENV PYTHONDONTWRITEBYTECODE=1

# Display Python output immediately
ENV PYTHONUNBUFFERED=1

# Set working directory inside container
WORKDIR /app

# STAGE 2B (marketplace image header): python:3.12-slim ships with no fonts
# at all. Stage 1 catalogue titles can be in Hindi/Tamil/Bengali/English
# (the app's existing supported languages), so proper Unicode script
# rendering needs real font files, not just Pillow's built-in Latin-only
# bitmap default font.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        fonts-noto-core \
        fonts-noto-extra \
    && rm -rf /var/lib/apt/lists/*

# Copy Python dependencies
COPY Backend/app/requirements.txt ./requirements.txt

# Install dependencies
RUN pip install --no-cache-dir -r requirements.txt

# Copy the FastAPI application
COPY Backend/app ./app

# Start FastAPI
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]