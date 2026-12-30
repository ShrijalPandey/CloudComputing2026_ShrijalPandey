# Start from a small Python image
FROM public.ecr.aws/docker/library/python:3.13-slim
WORKDIR /app

# Install the packages
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy the app
COPY main.py page.html requests.html ./

# Run as a normal user, not as root
RUN useradd appuser && chown appuser /app
USER appuser

# Start the app with Gunicorn on port 5000
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--threads", "4", "main:app"]
