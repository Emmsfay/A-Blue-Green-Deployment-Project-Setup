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

echo "🔍 Checking health of ${CONTAINER}..."

HEALTHY=false
for i in {1..10}; do
  STATUS=$(docker exec nginx-proxy curl -s -o /dev/null -w "%{http_code}" http://${CONTAINER}:8000 || true)
  if [ "$STATUS" -eq 200 ]; then
    HEALTHY=true
    break
  fi
  echo "⏳ Waiting for ${CONTAINER} to become healthy... (${i}/10)"
  sleep 1
done

if [ "$HEALTHY" = false ]; then
  echo "❌ ${CONTAINER} not healthy. Aborting switch."
  exit 1
fi

echo "✅ ${CONTAINER} healthy. Proceeding to switch traffic..."
sed -i "s/^ACTIVE_POOL=.*/ACTIVE_POOL=${TARGET}/" .env
docker-compose up -d --no-deps --build nginx

echo "🔁 Testing new deployment..."
sleep 2
STATUS=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080 || true)

if [ "$STATUS" -eq 200 ]; then
  echo "🎉 Traffic successfully switched to ${TARGET}."
else
  echo "⚠️ Switch failed! Rolling back to ${CURRENT}..."
  sed -i "s/^ACTIVE_POOL=.*/ACTIVE_POOL=${CURRENT}/" .env
  docker-compose up -d --no-deps --build nginx
  echo "🔙 Rolled back to ${CURRENT}."
fi
