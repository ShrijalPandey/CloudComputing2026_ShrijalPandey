import csv
import io
import json
import os
from datetime import datetime, timezone
from pathlib import Path

# Flask runs the web service
from flask import Flask, Response, jsonify, request, send_file

# Create the app
app = Flask(__name__)

# Smallest and largest value allowed for each input
LIMITS = {"battery": (1, 200), "start": (0, 100), "target": (0, 100),
          "charger": (1, 400), "price": (0, 10), "budget": (1, 1000)}

# On AWS this is the name of the Lambda function. On a laptop it is empty
LAMBDA_NAME = os.environ.get("LAMBDA_NAME")

# On a laptop, every calculation is saved in this file
LOG_FILE = Path(__file__).with_name("logs.csv")
COLUMNS = ["time_utc", "type", "battery", "start", "target", "charger",
           "price", "kwh", "cost", "minutes"]

# Every request to the service is saved in this file
REQUEST_FILE = Path(__file__).with_name("requests.csv")


# Current time in UTC
def time_now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")


# Read and check the inputs. Returns the values and an error message
def read_inputs(names):
    values = {}
    for name in names:
        low, high = LIMITS[name]
        # Read the input as a number (None if empty or text)
        number = request.args.get(name, type=float)
        if number is None or not low <= number <= high:
            return None, f"{name} must be a number from {low} to {high}"
        values[name] = number
    return values, None


# Send a message to the Lambda function and return its answer
def call_lambda(message):
    import boto3
    reply = boto3.client("lambda").invoke(FunctionName=LAMBDA_NAME, Payload=json.dumps(message))
    answer = json.loads(reply["Payload"].read())
    if "FunctionError" in reply:
        raise RuntimeError(answer)
    return answer


# Save one calculation: Lambda on AWS, a file on a laptop
def save_log(row):
    row = {name: str(row[name]) for name in COLUMNS}
    if LAMBDA_NAME:
        call_lambda({"action": "save", "row": row})
        return
    is_new = not LOG_FILE.exists()
    with open(LOG_FILE, "a", newline="") as file:
        writer = csv.DictWriter(file, COLUMNS)
        if is_new:
            writer.writeheader()
        writer.writerow(row)


# Read the saved calculations, newest first
def read_logs():
    if LAMBDA_NAME:
        return call_lambda({"action": "list"})
    if not LOG_FILE.exists():
        return []
    with open(LOG_FILE, newline="") as file:
        return list(csv.DictReader(file))[::-1]


# Work out the cost and time, save the result and send it to the page
def finish(kind, values, kwh, target):
    result = {"kwh": round(kwh, 2),
              "cost": round(kwh * values["price"], 2),
              "minutes": round(kwh / values["charger"] * 60),
              "target": round(target, 1)}

    # If saving fails, the user still gets the answer
    try:
        save_log({**values, **result, "time_utc": time_now(), "type": kind})
    except Exception:
        app.logger.exception("The calculation was not saved")

    return jsonify(result)


# Show the web page
@app.get("/")
def home():
    return send_file("page.html")


# Target mode: what does it cost to reach this battery level?
@app.get("/api/charge")
def charge():
    values, error = read_inputs(["battery", "start", "target", "charger", "price"])
    if error:
        return jsonify(error=error), 400
    if values["target"] <= values["start"]:
        return jsonify(error="target must be higher than start"), 400

    # Energy = battery size x percentage to add
    kwh = values["battery"] * (values["target"] - values["start"]) / 100
    return finish("Target", values, kwh, values["target"])


# Budget mode: how much can I charge with this money?
@app.get("/api/budget")
def budget():
    values, error = read_inputs(["battery", "start", "charger", "price", "budget"])
    if error:
        return jsonify(error=error), 400
    if values["start"] == 100:
        return jsonify(error="battery is already full"), 400

    # Energy needed to fill the battery
    kwh = values["battery"] * (100 - values["start"]) / 100

    # Buy less if the budget is too small to fill it (a price of 0 is free)
    if values["price"] > 0:
        kwh = min(kwh, values["budget"] / values["price"])

    # Battery level reached with this energy
    target = values["start"] + kwh / values["battery"] * 100
    return finish("Budget", values, kwh, target)


# Previous calculations, newest first
@app.get("/api/logs")
def logs():
    return jsonify(read_logs())


# Download the calculations as a file that opens in Excel
@app.get("/api/report")
def report():
    text = io.StringIO()
    writer = csv.DictWriter(text, COLUMNS)
    writer.writeheader()
    writer.writerows(read_logs())
    return Response(text.getvalue(), mimetype="text/csv", headers={
        "Content-Disposition": "attachment; filename=ev-charging-report.csv"})


# Save the time, method, address and status of each request
@app.after_request
def save_request(response):
    # Do not record visits to the request log page itself
    if request.path not in ("/requests", "/api/requests"):
        address = request.full_path.rstrip("?")[:200]
        with open(REQUEST_FILE, "a", newline="", encoding="utf-8") as file:
            csv.writer(file).writerow([time_now(), request.method, address, response.status_code])
    return response


# Show the request log page
@app.get("/requests")
def request_page():
    return send_file("requests.html")


# The 100 newest requests, newest first
@app.get("/api/requests")
def request_list():
    if not REQUEST_FILE.exists():
        return jsonify([])
    with open(REQUEST_FILE, newline="", encoding="utf-8") as file:
        return jsonify(list(csv.reader(file))[-100:][::-1])


# Start the service on this computer, port 5000
if __name__ == "__main__":
    app.run(port=5000)
