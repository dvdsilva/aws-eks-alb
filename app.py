from flask import Flask
from prometheus_client import Counter, Histogram, generate_latest
import socket
import time

app = Flask(__name__)

# Métricas Prometheus
REQUEST_COUNT = Counter('http_requests_total', 'Total HTTP Requests', ['method', 'endpoint', 'status'])
REQUEST_LATENCY = Histogram('http_request_latency_seconds', 'Request latency', ['endpoint'])

def get_container_ip():
    # resolve o IP do próprio hostname (normalmente o IP do container/pod)
    hostname = socket.gethostname()
    return socket.gethostbyname(hostname)

@app.get("/")
def root():
    start = time.time()
    hostname = socket.gethostname()
    ip = get_container_ip()
    
    # Registrar métricas
    REQUEST_COUNT.labels(method='GET', endpoint='/', status='200').inc()
    
    html = f"""
    <!DOCTYPE html>
    <html>
    <head>
        <title>Container Info</title>
        <style>
            body {{
                font-family: Arial, sans-serif;
                display: flex;
                justify-content: center;
                align-items: center;
                min-height: 100vh;
                margin: 0;
                background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            }}
            .container {{
                background: white;
                padding: 2rem;
                border-radius: 10px;
                box-shadow: 0 4px 6px rgba(0, 0, 0, 0.1);
                text-align: center;
            }}
            h1 {{
                color: #333;
                margin-bottom: 2rem;
            }}
            .info {{
                margin: 1rem 0;
            }}
            .label {{
                font-weight: bold;
                color: #667eea;
            }}
            .value {{
                color: #333;
                font-size: 1.2em;
            }}
        </style>
    </head>
    <body>
        <div class="container">
            <h1>Container Information</h1>
            <div class="info">
                <span class="label">Hostname:</span>
                <span class="value">{hostname}</span>
            </div>
            <div class="info">
                <span class="label">IP:</span>
                <span class="value">{ip}</span>
            </div>
        </div>
    </body>
    </html>
    """
    REQUEST_LATENCY.labels(endpoint='/').observe(time.time() - start)
    return html

@app.get("/health")
def health():
    start = time.time()
    REQUEST_COUNT.labels(method='GET', endpoint='/health', status='200').inc()
    REQUEST_LATENCY.labels(endpoint='/health').observe(time.time() - start)
    return "ok", 200

@app.get("/metrics")
def metrics():
    """Endpoint para métricas do Prometheus"""
    return generate_latest(), 200, {'Content-Type': 'text/plain; charset=utf-8'}

if __name__ == "__main__":
    # 0.0.0.0 para aceitar conexões externas (Docker/K8s)
    app.run(host="0.0.0.0", port=8080)