FROM python:3.12-slim
WORKDIR /app
# Install deps first so this layer is cached when only code changes
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py db.py ./
EXPOSE 5000
# 1 worker + threads: init_db() runs at import, so several workers would race on CREATE TABLE.
# Scaling is done with K8s replicas instead.
CMD ["gunicorn", "-b", "0.0.0.0:5000", "--workers", "1", "--threads", "4", "app:app"]
