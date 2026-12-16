"""End-to-end FastAPI REST & WebSocket integration tests against live RTL simulator."""

from __future__ import annotations

import threading
import time
from fastapi.testclient import TestClient

from backend.main import create_app
from backend.soc_controller import AXI4LiteSoCController


def test_rest_and_websocket_lifecycle():
    ctrl = AXI4LiteSoCController(rpc_timeout_s=5.0)
    app = create_app(ctrl)

    with TestClient(app) as client:
        # Initial stopped status
        r_st = client.get("/api/status")
        assert r_st.status_code == 200
        assert r_st.json()["state"] == "STOPPED"

        # AXI command before start returns 409 Conflict
        r_pre = client.post("/api/axi/read", json={"address": "0x00000000"})
        assert r_pre.status_code == 409

        with client.websocket_connect("/ws/events") as ws:
            snap = ws.receive_json()
            assert snap["event"] == "status_snapshot"
            assert snap["data"]["state"] == "STOPPED"

            # Start simulation
            r_start = client.post("/api/simulation/start")
            assert r_start.status_code == 200
            assert r_start.json()["state"] == "RUNNING"
            assert ws.receive_json()["event"] == "simulation_started"

            # AXI Write + Read (hex strings + WSTRB)
            r_wr = client.post(
                "/api/axi/write",
                json={"address": "0x0000000C", "data": "0x11223344", "wstrb": 0xF, "aw_w_skew": 2},
            )
            assert r_wr.status_code == 200
            assert r_wr.json()["bresp_name"] == "OKAY"

            r_wr2 = client.post(
                "/api/axi/write",
                json={"address": "0x0000000C", "data": "0xAA0000BB", "wstrb": 0x9},
            )
            assert r_wr2.status_code == 200

            r_rd = client.post("/api/axi/read", json={"address": "0x0000000C"})
            assert r_rd.status_code == 200
            assert r_rd.json()["rresp_name"] == "OKAY"
            assert r_rd.json()["data"] == 0xAA2233BB

            # Read all 17 registers via real AXI transactions
            r_regs = client.get("/api/registers")
            assert r_regs.status_code == 200
            regs = {item["name"]: item for item in r_regs.json()["registers"]}
            assert len(regs) == 17
            assert regs["RB3"]["value"] == 0xAA2233BB
            assert regs["PERIPH_ID"]["value"] == 0xA4100100

            # GPIO outputs + synchronized inputs
            client.post("/api/axi/write", json={"address": "0x00000200", "data": "0xCAFE0001"})
            client.post("/api/axi/write", json={"address": "0x00000204", "data": "0x0000FFFF"})
            client.post("/api/gpio/inputs", json={"value": "0xBEEF0000", "settle_cycles": 2})
            r_gpio = client.get("/api/gpio")
            assert r_gpio.status_code == 200
            assert r_gpio.json()["gpio_out_pin"] == 0xCAFE0001
            assert r_gpio.json()["gpio_oe_pin"] == 0x0000FFFF
            assert r_gpio.json()["registers"]["GPIO_IN"] == 0xBEEF0000

            # Counter + Interrupt assertion
            r_cnt = client.post(
                "/api/counter/configure",
                json={"threshold": 2, "enable": True, "auto_reload": False, "irq_en": True, "soft_rst": True},
            )
            assert r_cnt.status_code == 200
            client.post("/api/simulation/step", json={"cycles": 4})
            r_irq = client.get("/api/interrupt")
            assert r_irq.status_code == 200
            assert r_irq.json()["irq_out"] == 1
            assert r_irq.json()["ovf_sticky"] is True

            # Unmapped DECERR & invalid negative address validation
            r_dec = client.post("/api/axi/read", json={"address": "0x00000300"})
            assert r_dec.status_code == 200
            assert r_dec.json()["rresp_name"] == "DECERR"
            assert r_dec.json()["data"] == 0xDEAD_BEEF

            r_bad = client.post("/api/axi/read", json={"address": -5})
            assert r_bad.status_code == 400

            # Reset returns 200 and clears registers + IRQ
            r_rst = client.post("/api/simulation/reset", json={"cycles": 4})
            assert r_rst.status_code == 200
            assert client.post("/api/axi/read", json={"address": "0x0000000C"}).json()["data"] == 0
            assert client.get("/api/interrupt").json()["irq_out"] == 0

            # Concurrent conflicting HTTP request test -> 409 Conflict
            codes: list[int] = []
            t = threading.Thread(
                target=lambda: codes.append(
                    client.post("/api/simulation/step", json={"cycles": 4000}).status_code
                )
            )
            t.start()
            deadline = time.monotonic() + 2.0
            while not ctrl.get_status()["busy"] and time.monotonic() < deadline:
                time.sleep(0.001)
            r_busy = client.post("/api/axi/write", json={"address": "0x00000000", "data": 1})
            t.join(timeout=5.0)
            assert 200 in codes
            assert r_busy.status_code == 409

            # Stop simulation
            r_stop = client.post("/api/simulation/stop")
            assert r_stop.status_code == 200
            assert r_stop.json()["state"] == "STOPPED"


def test_websocket_event_stream_events():
    """Verify exact WebSocket event types emitted across start/write/read/gpio/irq/reset/stop."""
    ctrl = AXI4LiteSoCController(rpc_timeout_s=5.0)
    app = create_app(ctrl)

    with TestClient(app) as client:
        with client.websocket_connect("/ws/events") as ws:
            assert ws.receive_json()["event"] == "status_snapshot"

            client.post("/api/simulation/start")
            assert ws.receive_json()["event"] == "simulation_started"

            client.post("/api/axi/write", json={"address": "0x00000000", "data": "0x12345678"})
            seen = [ws.receive_json()["event"], ws.receive_json()["event"]]
            assert "axi_write" in seen and "register_changed" in seen

            client.post("/api/axi/read", json={"address": "0x00000000"})
            assert ws.receive_json()["event"] == "axi_read"

            client.post("/api/gpio/inputs", json={"value": "0x0000A5A5", "settle_cycles": 2})
            assert ws.receive_json()["event"] == "gpio_changed"

            client.post(
                "/api/counter/configure",
                json={"threshold": 1, "enable": True, "auto_reload": False, "irq_en": True, "soft_rst": True},
            )
            client.post("/api/simulation/step", json={"cycles": 3})
            burst_events = []
            # Expect threshold write + ctrl write + interrupt_event
            for _ in range(5):
                burst_events.append(ws.receive_json()["event"])
            assert "interrupt_event" in burst_events

            client.post("/api/simulation/reset", json={"cycles": 4})
            rst_events = [ws.receive_json()["event"], ws.receive_json()["event"]]
            assert set(rst_events) == {"interrupt_event", "simulation_reset"}

            client.post("/api/simulation/stop")
            assert ws.receive_json()["event"] == "simulation_stopped"
