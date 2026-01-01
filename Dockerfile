ARG BUILDPLATFORM=linux/arm64
FROM --platform=${BUILDPLATFORM} python:3.12-slim

FROM python:3.12-slim

WORKDIR /app

# Instala dependências
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copia o código
COPY app.py .

EXPOSE 8080

# Boa prática: não rodar como root
RUN useradd -m appuser
USER appuser

CMD ["python", "app.py"]