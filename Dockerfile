FROM python:3.12-slim
WORKDIR /app
COPY godot_project/builds/web/ .
RUN cat index.pck.part_* > index.pck && rm -f index.pck.part_*
EXPOSE 8080
CMD ["python3", "serve.py", "8080"]
