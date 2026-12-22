FROM python:3.12-slim
WORKDIR /app
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
COPY booking-service/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY booking.proto .
RUN python -m grpc_tools.protoc -I. --python_out=. --grpc_python_out=. booking.proto
COPY booking-service/*.py ./
EXPOSE 9090
CMD ["python", "server.py"]
