# 🚀 Blue-Green Deployment with Nginx & Docker Compose

This project implements a **Blue-Green Deployment** setup using **Docker Compose** and **Nginx** to achieve **zero downtime deployments** between two backend environments (`blue` and `green`).  
All traffic is routed through Nginx, which dynamically switches between environments using the `ACTIVE_POOL` environment variable.  
This setup follows all the given task constraints and ensures seamless rollback in case of failure.

---

## 🎯 Objectives
- Orchestrate Nginx, Blue, and Green backends via **Docker Compose**
- Dynamically load configuration based on `$ACTIVE_POOL`
- Expose Blue and Green apps on **8081** and **8082**
- Use **Nginx** as the **only entry point** for all traffic
- Support zero downtime and switch within **≤10 seconds**
- Follow all task constraints (no Kubernetes, Swarm, or direct bypass)

---

## ⚙️ Constraints
✅ Use Docker Compose to orchestrate Nginx, app_blue, and app_green  
✅ Template Nginx config from `ACTIVE_POOL` and support `nginx -s reload`  
✅ Expose Blue/Green on **8081/8082** for direct testing  
❌ No Kubernetes, no swarm, no service meshes  
❌ No building or modifying app images in CI  
❌ Do not bypass Nginx for main service endpoint  
⚠️ Request handling should not exceed **10 seconds**

---

## 🧰 Tools Used
- **Docker & Docker Compose** – for container orchestration  
- **Nginx** – as reverse proxy and load balancer  
- **Python (Flask)** – for simple backend apps  
- **envsubst** – for Nginx templating  
- **.env** – to control active deployment environment

---

## 📂 Folder Structure
```bash
blue-green-deploy/
├── blue/
│ ├── app.py
│ └── Dockerfile
├── green/
│ ├── app.py
│ └── Dockerfile
├── nginx/
│ └── nginx.conf.template
├── .env
├── docker-compose.yml
├── switch.sh
├── README.md
└── DECISION.md (optional)
```

---
#Create parent directory and cd into directory
```bash
mkdir blue-green-deploy
cd blue-green-deploy
```

## 🧾 Environment Setup

### Step 1 - Create `.env`
```bash
nano .env
ACTIVE_POOL=blue
```

Step2 – Blue Backend (blue/app.py)

#Create a directory and Cd into the directory
```bash
mkdir blue && cd blue
nano app.py
```

```bash
from flask import Flask, jsonify
app = Flask(__name__)

@app.route('/')
def home():
    return jsonify({"status": "ok", "app": "blue"})

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8000)
```

Create Dockerfile for blueapp
```bash
nano blue/Dockerfile
```

Paste this
```bash
#dockerfile

FROM python:3.9-slim
WORKDIR /app
COPY app.py .
RUN pip install flask
CMD ["python", "app.py"]
```


Step3 – Green Backend (green/app.py)

```bash
mkdir green && cd green
nano app.py
```

```bash
from flask import Flask, jsonify
app = Flask(__name__)

@app.route('/')
def home():
    return jsonify({"status": "ok", "app": "green"})

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8000)
```
```bash
nano green/Dockerfile
```

Create Dockerfile for greenapp
```bash
#dockerfile

FROM python:3.9-slim
WORKDIR /app
COPY app.py .
RUN pip install flask
CMD ["python", "app.py"]
```


Step 6: Create Nginx Template

```bash
mkdir nginx
nano nginx.conf.template
```

Paste this...
```bash
events {}

http {
    upstream backend {
        server backend-blue:8000 max_fails=1 fail_timeout=5s;
        server backend-green:8000 backup;
    }

    map $ACTIVE_POOL $target_backend {
        default backend-blue;
        blue backend-blue;
        green backend-green;
    }

    server {
        listen 80;

        location / {
            proxy_pass http://$target_backend;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_intercept_errors on;
            proxy_next_upstream error timeout invalid_header http_500 http_502 http_503 http_504;
            proxy_next_upstream_tries 2;
        }
    }
}
```

Step 7: Create docker-compose.yml
```bash
nano docker-compose.yml
```
Paste...
```bash
version: '3.8'

services:
  backend-blue:
    build: ./blue
    container_name: backend-blue
    ports:
      - "8081:8000"
    restart: always

  backend-green:
    build: ./green
    container_name: backend-green
    ports:
      - "8082:8000"
    restart: always

  nginx:
    image: nginx:latest
    container_name: nginx-proxy
    volumes:
      - ./nginx/nginx.conf.template:/etc/nginx/nginx.conf:ro
    ports:
      - "8080:80"
    environment:
      - ACTIVE_POOL=${ACTIVE_POOL}
    depends_on:
      - backend-blue
      - backend-green
```

Step 8: Create switch.sh Script (Auto Rollback)
```bash
nano switch.sh
```

```bash
#!/bin/bash
# Blue-Green Deployment Switch Script with Auto Rollback

set -e
TARGET="$1"

if [ -z "$TARGET" ]; then
  echo "Usage: ./switch.sh [blue|green]"
  exit 1
fi

if [ "$TARGET" != "blue" ] && [ "$TARGET" != "green" ]; then
  echo "Error: Target must be 'blue' or 'green'"
  exit 1
fi

CURRENT=$(grep ACTIVE_POOL .env | cut -d '=' -f2)
CONTAINER="backend-${TARGET}"

echo "Checking health of ${CONTAINER}..."

HEALTHY=false
for i in {1..10}; do
  STATUS=$(docker exec nginx-proxy curl -s -o /dev/null -w "%{http_code}" http://${CONTAINER}:8000 || true)
  if [ "$STATUS" -eq 200 ]; then
    HEALTHY=true
    break
  fi
  echo "Waiting for ${CONTAINER} to become healthy... (${i}/10)"
  sleep 1
done

if [ "$HEALTHY" = false ]; then
  echo "${CONTAINER} not healthy. Aborting switch."
  exit 1
fi

echo "${CONTAINER} healthy. Proceeding to switch traffic..."
sed -i "s/^ACTIVE_POOL=.*/ACTIVE_POOL=${TARGET}/" .env
docker-compose up -d --no-deps --build nginx

echo " Testing new deployment..."
sleep 2
STATUS=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080 || true)

if [ "$STATUS" -eq 200 ]; then
  echo " Traffic successfully switched to ${TARGET}."
else
  echo "Switch failed! Rolling back to ${CURRENT}..."
  sed -i "s/^ACTIVE_POOL=.*/ACTIVE_POOL=${CURRENT}/" .env
  docker-compose up -d --no-deps --build nginx
  echo "🔙 Rolled back to ${CURRENT}."
fi
```

Make executable:

```bash
chmod +x switch.sh
```

```bash
#Start All Containers
docker compose up -d --build

#Access via Browser
http://localhost:8080


#You’ll see:

{"status": "ok", "app": "blue"}

#Switch to Green
./switch.sh green
```
