"""Plays both ends of the chain for the data product "shipments".

    python chain_demo.py --events 600 --requests 200 --errors 0     # healthy
    python chain_demo.py --events 20  --requests 200 --errors 0     # too few events
    python chain_demo.py --events 600 --requests 200 --errors 20    # API fails (percent)

Start: sends real events to the event hub, reads them back and reports how many it
processed. End: starts a small API and calls it. Both write the product into the
telemetry, because neither Event Hubs nor the API knows what a data product is.

Needs APPLICATIONINSIGHTS_CONNECTION_STRING and EVENTHUB_NAMESPACE (outputs of main.tf).
"""
import argparse
import datetime as dt
import json
import os
import threading
import time
import urllib.error
import urllib.request

from azure.monitor.opentelemetry import configure_azure_monitor

PRODUCT = "shipments"
HUB = "warehouse-events"  # shared: "deliveries" sends to the same hub

# Before Flask is imported, so that every request is recorded. Without sampling.
configure_azure_monitor(sampling_ratio=1.0)

from flask import Flask, jsonify  # noqa: E402
from opentelemetry import metrics, trace  # noqa: E402

processed = metrics.get_meter("warehouse-consumer").create_counter("events_processed")


# --- The start of the chain ----------------------------------------------------

def send_and_process(count):
    from azure.eventhub import EventData, EventHubConsumerClient, EventHubProducerClient
    from azure.identity import DefaultAzureCredential

    target = dict(fully_qualified_namespace=os.environ["EVENTHUB_NAMESPACE"], eventhub_name=HUB,
                  credential=DefaultAzureCredential())
    start = dt.datetime.now(dt.timezone.utc) - dt.timedelta(seconds=5)
    with EventHubProducerClient(**target) as producer:
        batch = producer.create_batch()
        for i in range(count):
            event = EventData(json.dumps({"product": PRODUCT, "shipment_id": f"s-{i}"}))
            try:
                batch.add(event)
            except ValueError:  # this batch is full
                producer.send_batch(batch)
                batch = producer.create_batch()
                batch.add(event)
        producer.send_batch(batch)

    seen = 0
    consumer = EventHubConsumerClient(consumer_group="$Default", **target)

    def on_batch(context, events):
        nonlocal seen
        for event in events:
            # The product is in the event. Without this line, nobody can count per product.
            processed.add(1, {"product": json.loads(event.body_as_str())["product"]})
        seen += len(events)
        if seen >= count or not events:
            threading.Thread(target=consumer.close).start()

    consumer.receive_batch(on_event_batch=on_batch, starting_position=start, max_wait_time=30)
    return seen


# --- The end of the chain ------------------------------------------------------

app = Flask(__name__)


@app.before_request
def tag_product():
    trace.get_current_span().set_attribute("product", PRODUCT)


@app.get("/shipments/<int:number>")
def shipment(number):
    if number % 100 < app.config["ERRORS"]:
        return jsonify(error="table not readable"), 500
    return jsonify(shipment_id=f"s-{number}")


def call_api(count, errors, port=8765):
    from werkzeug.serving import make_server

    app.config["ERRORS"] = errors
    server = make_server("127.0.0.1", port, app)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    good = 0
    for i in range(count):
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/shipments/{i}") as response:
                good += response.status == 200
        except urllib.error.HTTPError:
            pass
    server.shutdown()
    return good


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--events", type=int, default=600)
    parser.add_argument("--requests", type=int, default=200)
    parser.add_argument("--errors", type=int, default=0, help="percent of requests that fail")
    args = parser.parse_args()

    if args.events:
        print(f"events processed: {send_and_process(args.events)} of {args.events}")
    if args.requests:
        print(f"requests succeeded: {call_api(args.requests, args.errors)} of {args.requests}")
    metrics.get_meter_provider().force_flush()
    trace.get_tracer_provider().force_flush()
    time.sleep(5)
