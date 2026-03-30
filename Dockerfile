FROM python:3.12-slim
WORKDIR /app
COPY godot_project/builds/web/ .
EXPOSE 8080
CMD ["python3", "serve.py", "8080"]
