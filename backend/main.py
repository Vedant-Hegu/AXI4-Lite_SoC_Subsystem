"""FastAPI backend and WebSocket event stream for AXI4-Lite SoC Explorer."""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
from typing import Annotated, Any

from fastapi import Body, FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, BeforeValidator, Field

from backend.soc_controller import (
    AXI4LiteSoCController,
    ConcurrentCommandError,
    ExplorerError,
    SimulationAlreadyRunningError,
    SimulationCrashError,
    SimulationNotRunningError,
    SimulationTimeoutError,
    ValidationError,
)


def _parse_int_or_hex(v: Any) -> int:
    if isinstance(v, bool):
        raise ValueError("Boolean is not a valid integer/hex value")
    if isinstance(v, int):
        return v
    if isinstance(v, str):
        return int(v.strip(), 0)
    raise ValueError(f"Expected int or hex string, got {type(v).__name__}")


IntLike = Annotated[int, BeforeValidator(_parse_int_or_hex)]


class ResetRequest(BaseModel):
    cycles: int = Field(default=4, ge=1, le=1000)


class StepRequest(BaseModel):
    cycles: int = Field(default=1, ge=1, le=100000)


class AXIReadRequest(BaseModel):
    address: IntLike
    rready_delay: int = Field(default=0, ge=0, le=64)
    timeout_cycles: int = Field(default=64, ge=1, le=10000)
    prot: int = Field(default=0, ge=0, le=7)


class AXIWriteRequest(BaseModel):
    address: IntLike
    data: IntLike
    wstrb: int = Field(default=0xF, ge=0, le=0xF)
    aw_w_skew: int = Field(default=0, ge=-32, le=32)
    bready_delay: int = Field(default=0, ge=0, le=64)
    timeout_cycles: int = Field(default=64, ge=1, le=10000)
    prot: int = Field(default=0, ge=0, le=7)


class GpioInputRequest(BaseModel):
    value: IntLike
    settle_cycles: int = Field(default=0, ge=0, le=1000)


class CounterConfigRequest(BaseModel):
    threshold: IntLike
    enable: bool = True
    auto_reload: bool = False
    irq_en: bool = True
    soft_rst: bool = True


def _raise_http(exc: ExplorerError) -> None:
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if isinstance(
        exc, (SimulationNotRunningError, SimulationAlreadyRunningError, ConcurrentCommandError)
    ):
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    if isinstance(exc, SimulationTimeoutError):
        raise HTTPException(status_code=504, detail=str(exc)) from exc
    if isinstance(exc, SimulationCrashError):
        raise HTTPException(status_code=500, detail=str(exc)) from exc
    raise HTTPException(status_code=500, detail=str(exc)) from exc


def create_app(ctrl: AXI4LiteSoCController | None = None) -> FastAPI:
    controller = ctrl if ctrl is not None else AXI4LiteSoCController()

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        try:
            yield
        finally:
            controller.shutdown_if_running()

    app = FastAPI(
        title="AXI4-Lite SoC Explorer Backend",
        version="1.0.0",
        description="Persistent Cocotb + Icarus Verilog AXI4-Lite SoC backend API",
        lifespan=lifespan,
    )
    app.state.controller = controller

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.get("/api/status")
    def get_status() -> dict[str, Any]:
        return controller.get_status()

    @app.post("/api/simulation/start")
    def start_simulation() -> dict[str, Any]:
        try:
            return controller.start_simulation()
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/simulation/stop")
    def stop_simulation() -> dict[str, Any]:
        try:
            return controller.stop_simulation()
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/simulation/reset")
    def reset_soc(req: ResetRequest = Body(default_factory=ResetRequest)) -> dict[str, Any]:
        try:
            return controller.reset_soc(cycles=req.cycles)
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/simulation/step")
    def step_cycles(req: StepRequest) -> dict[str, Any]:
        try:
            return controller.step_cycles(cycles=req.cycles)
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/axi/read")
    def axi_read(req: AXIReadRequest) -> dict[str, Any]:
        try:
            res = controller.read_register(
                address=req.address,
                rready_delay=req.rready_delay,
                timeout_cycles=req.timeout_cycles,
                prot=req.prot,
            )
            res["hex_address"] = f"0x{res['addr']:08X}"
            res["hex_data"] = f"0x{res['data']:08X}"
            return res
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/axi/write")
    def axi_write(req: AXIWriteRequest) -> dict[str, Any]:
        try:
            res = controller.write_register(
                address=req.address,
                data=req.data,
                wstrb=req.wstrb,
                aw_w_skew=req.aw_w_skew,
                bready_delay=req.bready_delay,
                timeout_cycles=req.timeout_cycles,
                prot=req.prot,
            )
            res["hex_address"] = f"0x{res['addr']:08X}"
            res["hex_data"] = f"0x{res['data']:08X}"
            return res
        except ExplorerError as exc:
            _raise_http(exc)

    @app.get("/api/registers")
    def get_registers() -> dict[str, Any]:
        try:
            regs = controller.read_all_registers()
            return {"count": len(regs), "registers": regs, "status": controller.get_status()}
        except ExplorerError as exc:
            _raise_http(exc)

    @app.get("/api/gpio")
    def get_gpio() -> dict[str, Any]:
        try:
            return controller.read_gpio_outputs()
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/gpio/inputs")
    def set_gpio_inputs(req: GpioInputRequest) -> dict[str, Any]:
        try:
            return controller.set_gpio_inputs(value=req.value, settle_cycles=req.settle_cycles)
        except ExplorerError as exc:
            _raise_http(exc)

    @app.post("/api/counter/configure")
    def configure_counter(req: CounterConfigRequest) -> dict[str, Any]:
        try:
            return controller.configure_counter(
                threshold=req.threshold,
                enable=req.enable,
                auto_reload=req.auto_reload,
                irq_en=req.irq_en,
                soft_rst=req.soft_rst,
            )
        except ExplorerError as exc:
            _raise_http(exc)

    @app.get("/api/interrupt")
    def get_interrupt() -> dict[str, Any]:
        try:
            return controller.read_interrupt_status()
        except ExplorerError as exc:
            _raise_http(exc)

    @app.websocket("/ws/events")
    async def websocket_events(websocket: WebSocket) -> None:
        await websocket.accept()
        loop = asyncio.get_running_loop()
        q = controller.subscribe_events(loop)

        async def _sender() -> None:
            while True:
                evt = await q.get()
                await websocket.send_json(evt)

        async def _receiver() -> None:
            while True:
                await websocket.receive_text()

        sender_task = asyncio.create_task(_sender())
        receiver_task = asyncio.create_task(_receiver())
        try:
            await websocket.send_json({"event": "status_snapshot", "data": controller.get_status()})
            _, pending = await asyncio.wait(
                {sender_task, receiver_task},
                return_when=asyncio.FIRST_COMPLETED,
            )
            for p in pending:
                p.cancel()
        except WebSocketDisconnect:
            sender_task.cancel()
            receiver_task.cancel()
        finally:
            controller.unsubscribe_events(q)

    return app


app = create_app()
