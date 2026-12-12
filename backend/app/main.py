"""Development API for BAKE TAXI. Not production-hardened yet."""
from __future__ import annotations

import json
import os
import sqlite3
import threading
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, Header, HTTPException, Query
from pydantic import BaseModel, Field, field_validator

BASE_DIR = Path(__file__).resolve().parents[1]
DB_PATH = Path(os.getenv("BAKE_TAXI_DB_PATH", os.getenv("JIBEK_DB_PATH", BASE_DIR / "jibek.sqlite3")))
_LOCK = threading.RLock()

Service = Literal["cityTaxi", "intercity", "parcel", "intercityParcel", "freight", "towTruck", "mobileTire"]
Status = Literal["searching", "accepted", "driverArriving", "inProgress", "completed", "cancelled"]
ALLOWED_TRANSITIONS = {
    "accepted": {"driverArriving", "cancelled"},
    "driverArriving": {"inProgress", "cancelled"},
    "inProgress": {"completed", "cancelled"},
    "completed": set(),
    "cancelled": set(),
}

class Point(BaseModel):
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    address: str | None = Field(default=None, max_length=300)

class OrderCreate(BaseModel):
    service: Service
    pickup: Point
    destination: Point
    stops: list[Point] = Field(default_factory=list, max_length=1)
    vehicleClass: str | None = Field(default=None, max_length=40, validate_default=True)
    note: str | None = Field(default=None, max_length=500)
    priceKzt: int = Field(default=250, ge=250, le=10000000)

    @field_validator("vehicleClass")
    @classmethod
    def require_vehicle_for_city_taxi(cls, value, info):
        if info.data.get("service") == "cityTaxi" and not (value or "").strip():
            raise ValueError("Для городского такси выберите класс автомобиля")
        return value

    @field_validator("note")
    @classmethod
    def require_details_for_assistance_services(cls, value, info):
        service = info.data.get("service")
        if service in {"parcel", "intercityParcel", "freight", "towTruck", "mobileTire"} and not (value or "").strip():
            messages = {
                "parcel": "Опишите посылку и что нужно доставить",
                "intercityParcel": "Опишите посылку и что нужно доставить",
                "freight": "Опишите груз, габариты и адрес доставки",
                "towTruck": "Укажите автомобиль и характер поломки",
                "mobileTire": "Укажите размер колёс и проблему",
            }
            raise ValueError(messages[service])
        return value

    def validate_points_differ(self):
        if (self.pickup.latitude, self.pickup.longitude) == (
            self.destination.latitude, self.destination.longitude
        ):
            raise ValueError("Точки отправления и назначения совпадают")
        for stop in self.stops:
            if (stop.latitude, stop.longitude) in {
                (self.pickup.latitude, self.pickup.longitude),
                (self.destination.latitude, self.destination.longitude),
            }:
                raise ValueError("Остановка должна отличаться от начала и конца маршрута")

class OrderOut(BaseModel):
    id: str
    service: Service
    pickup: Point
    destination: Point
    vehicleClass: str | None
    note: str | None
    passengerId: str
    driverId: str | None
    status: Status
    createdAt: str
    stops: list[Point] = Field(default_factory=list)
    priceKzt: int = 250
    boostCount: int = 0
    driver_lat: float | None = None
    driver_lon: float | None = None
    driver_bearing: float | None = None

class DriverLocationUpdate(BaseModel):
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    bearing: float = Field(ge=0, lt=360)

class BoostUpdate(BaseModel):
    amountKzt: Literal[250] = 250

class StatusUpdate(BaseModel):
    status: Status

class DriverPresenceUpdate(BaseModel):
    isOnline: bool
    services: list[Service] = Field(default_factory=list)

    @field_validator("services")
    @classmethod
    def online_requires_services(cls, value, info):
        if info.data.get("isOnline") and not value:
            raise ValueError("Выберите хотя бы одну услугу")
        return list(dict.fromkeys(value))

class ParcelServiceToggle(BaseModel):
    enabled: bool

app = FastAPI(title="BAKE TAXI API", version="0.1.0")
DB_PATH.parent.mkdir(parents=True, exist_ok=True)

@contextmanager
def connection():
    conn = sqlite3.connect(DB_PATH, timeout=10, isolation_level=None)
    conn.row_factory = sqlite3.Row
    try:
        yield conn
    finally:
        conn.close()

def init_db():
    with _LOCK, connection() as db:
        db.execute("""
        CREATE TABLE IF NOT EXISTS orders (
          id TEXT PRIMARY KEY,
          service TEXT NOT NULL,
          pickup_lat REAL NOT NULL, pickup_lon REAL NOT NULL, pickup_address TEXT,
          destination_lat REAL NOT NULL, destination_lon REAL NOT NULL, destination_address TEXT,
          vehicle_class TEXT, note TEXT, passenger_id TEXT NOT NULL,
          driver_id TEXT, status TEXT NOT NULL, created_at TEXT NOT NULL,
          stops_json TEXT NOT NULL DEFAULT '[]',
          price_kzt INTEGER NOT NULL DEFAULT 250,
          boost_count INTEGER NOT NULL DEFAULT 0,
          driver_lat REAL, driver_lon REAL, driver_bearing REAL
        )
        """)
        columns = {row["name"] for row in db.execute("PRAGMA table_info(orders)")}
        if "stops_json" not in columns:
            db.execute("ALTER TABLE orders ADD COLUMN stops_json TEXT NOT NULL DEFAULT '[]'")
        if "price_kzt" not in columns:
            db.execute("ALTER TABLE orders ADD COLUMN price_kzt INTEGER NOT NULL DEFAULT 250")
        if "boost_count" not in columns:
            db.execute("ALTER TABLE orders ADD COLUMN boost_count INTEGER NOT NULL DEFAULT 0")
        if "driver_lat" not in columns:
            db.execute("ALTER TABLE orders ADD COLUMN driver_lat REAL")
        if "driver_lon" not in columns:
            db.execute("ALTER TABLE orders ADD COLUMN driver_lon REAL")
        if "driver_bearing" not in columns:
            db.execute("ALTER TABLE orders ADD COLUMN driver_bearing REAL")
        db.execute("CREATE INDEX IF NOT EXISTS idx_orders_status_service ON orders(status, service)")
        db.execute("""CREATE TABLE IF NOT EXISTS service_settings (
          setting_key TEXT PRIMARY KEY, setting_value TEXT NOT NULL, updated_at TEXT NOT NULL
        )""")
        db.execute("""INSERT OR IGNORE INTO service_settings(setting_key,setting_value,updated_at)
                      VALUES('parcel_enabled','true',?)""",
                   (datetime.now(timezone.utc).isoformat(),))
        db.execute("""
        CREATE TABLE IF NOT EXISTS driver_presence (
          driver_id TEXT PRIMARY KEY,
          is_online INTEGER NOT NULL,
          services_json TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """)

init_db()

def dev_identity(x_dev_user_id: str | None) -> str:
    # Temporary identity shim for local integration tests only.
    # Replace with verified JWT authentication before any public deployment.
    if not x_dev_user_id or not x_dev_user_id.strip() or len(x_dev_user_id) > 100:
        raise HTTPException(401, "Требуется авторизация")
    return x_dev_user_id.strip()

def admin_identity(x_dev_user_id: str | None) -> str:
    user_id = dev_identity(x_dev_user_id)
    allowed = {item.strip() for item in os.getenv("BAKE_TAXI_ADMIN_IDS", "").split(",") if item.strip()}
    if not allowed or user_id not in allowed:
        raise HTTPException(403, "Нет прав администратора")
    return user_id

def parcel_service_enabled(db: sqlite3.Connection) -> bool:
    row = db.execute("SELECT setting_value FROM service_settings WHERE setting_key='parcel_enabled'").fetchone()
    return row is None or row["setting_value"].lower() == "true"

def row_to_order(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"], "service": row["service"],
        "pickup": {"latitude": row["pickup_lat"], "longitude": row["pickup_lon"], "address": row["pickup_address"]},
        "destination": {"latitude": row["destination_lat"], "longitude": row["destination_lon"], "address": row["destination_address"]},
        "vehicleClass": row["vehicle_class"], "note": row["note"],
        "passengerId": row["passenger_id"], "driverId": row["driver_id"],
        "status": row["status"], "createdAt": row["created_at"],
        "stops": json.loads(row["stops_json"] or "[]"),
        "priceKzt": row["price_kzt"], "boostCount": row["boost_count"],
        "driver_lat": row["driver_lat"], "driver_lon": row["driver_lon"],
        "driver_bearing": row["driver_bearing"],
    }

@app.get("/health")
def health():
    return {"status": "ok", "service": "bake-taxi-api"}

@app.get("/v1/config/services")
def public_service_config():
    with connection() as db:
        return {"parcelEnabled": parcel_service_enabled(db)}

@app.put("/v1/admin/services/parcel")
def set_parcel_service(body: ParcelServiceToggle, x_dev_user_id: str | None = Header(default=None)):
    admin_id = admin_identity(x_dev_user_id)
    updated = datetime.now(timezone.utc).isoformat()
    with _LOCK, connection() as db:
        db.execute("""INSERT INTO service_settings(setting_key,setting_value,updated_at)
                      VALUES('parcel_enabled',?,?)
                      ON CONFLICT(setting_key) DO UPDATE SET setting_value=excluded.setting_value,
                      updated_at=excluded.updated_at""", (str(body.enabled).lower(), updated))
    return {"parcelEnabled": body.enabled, "updatedAt": updated, "updatedBy": admin_id}

@app.get("/v1/admin/parcels")
def admin_parcel_orders(x_dev_user_id: str | None = Header(default=None)):
    admin_identity(x_dev_user_id)
    with connection() as db:
        rows = db.execute("""SELECT * FROM orders WHERE service='intercityParcel'
                             ORDER BY created_at DESC LIMIT 500""").fetchall()
    return [row_to_order(row) for row in rows]

@app.post("/v1/orders", response_model=OrderOut, status_code=201)
def create_order(body: OrderCreate, x_dev_user_id: str | None = Header(default=None)):
    passenger_id = dev_identity(x_dev_user_id)
    if body.service == "intercityParcel":
        with connection() as db:
            if not parcel_service_enabled(db):
                raise HTTPException(409, "Приём заказов на посылки временно отключён")
    try:
        body.validate_points_differ()
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    order_id = str(uuid.uuid4())
    created = datetime.now(timezone.utc).isoformat()
    with _LOCK, connection() as db:
        db.execute(
            """INSERT INTO orders (
                 id, service, pickup_lat, pickup_lon, pickup_address,
                 destination_lat, destination_lon, destination_address,
                 vehicle_class, note, passenger_id, driver_id, status, created_at, stops_json,
                 price_kzt, boost_count
               ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
            (order_id, body.service, body.pickup.latitude, body.pickup.longitude,
             body.pickup.address, body.destination.latitude, body.destination.longitude,
             body.destination.address, body.vehicleClass, body.note, passenger_id,
             None, "searching", created, json.dumps([point.model_dump() for point in body.stops]),
             body.priceKzt, 0),
        )
        row = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
    return row_to_order(row)

@app.put("/v1/driver/presence")
def update_driver_presence(
    body: DriverPresenceUpdate,
    x_dev_user_id: str | None = Header(default=None),
):
    driver_id = dev_identity(x_dev_user_id)
    updated = datetime.now(timezone.utc).isoformat()
    with _LOCK, connection() as db:
        if not body.isOnline:
            active_order = db.execute(
                """SELECT id FROM orders
                   WHERE driver_id=?
                     AND status IN ('accepted','driverArriving','inProgress')
                   LIMIT 1""",
                (driver_id,),
            ).fetchone()
            if active_order is not None:
                raise HTTPException(
                    409,
                    "Завершите текущий заказ перед отключением от линии",
                )
        db.execute(
            """INSERT INTO driver_presence(driver_id,is_online,services_json,updated_at)
               VALUES(?,?,?,?)
               ON CONFLICT(driver_id) DO UPDATE SET
                 is_online=excluded.is_online,
                 services_json=excluded.services_json,
                 updated_at=excluded.updated_at""",
            (driver_id, int(body.isOnline), json.dumps(body.services), updated),
        )
    return {
        "driverId": driver_id,
        "isOnline": body.isOnline,
        "services": body.services,
        "updatedAt": updated,
    }


@app.get("/v1/driver/orders/available", response_model=list[OrderOut])
def available_orders(
    services: list[Service] = Query(...),
    x_dev_user_id: str | None = Header(default=None),
):
    driver_id = dev_identity(x_dev_user_id)
    if not services:
        return []
    with connection() as db:
        presence = db.execute(
            "SELECT is_online, services_json FROM driver_presence WHERE driver_id=?",
            (driver_id,),
        ).fetchone()
        # Only drivers who explicitly went online may receive work. The
        # server-side service selection is authoritative; query parameters
        # can narrow it but can never add services the driver did not select.
        if presence is None or not presence["is_online"]:
            return []
        enabled_services = set(json.loads(presence["services_json"]))
        allowed_services = [service for service in services if service in enabled_services]
        # Parcel requests are published in the same intercity feed.
        if "intercity" in allowed_services and "intercityParcel" not in allowed_services:
            allowed_services.append("intercityParcel")
        if "intercityParcel" in allowed_services and not parcel_service_enabled(db):
            allowed_services.remove("intercityParcel")
        if not allowed_services:
            return []
        marks = ",".join("?" for _ in allowed_services)
        rows = db.execute(
            f"SELECT * FROM orders WHERE status='searching' AND passenger_id != ? AND service IN ({marks}) ORDER BY created_at",
            (driver_id, *allowed_services),
        ).fetchall()
    return [row_to_order(row) for row in rows]

@app.post("/v1/orders/{order_id}/boost", response_model=OrderOut)
def boost_order(order_id: str, body: BoostUpdate, x_dev_user_id: str | None = Header(default=None)):
    passenger_id = dev_identity(x_dev_user_id)
    with _LOCK, connection() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if row is None:
            db.rollback()
            raise HTTPException(404, "Заявка не найдена")
        if row["passenger_id"] != passenger_id:
            db.rollback()
            raise HTTPException(403, "Только пассажир может повысить цену")
        if row["status"] != "searching":
            db.rollback()
            raise HTTPException(409, "Повысить цену можно только пока ищем водителя")
        db.execute("UPDATE orders SET price_kzt=price_kzt+?, boost_count=boost_count+1 WHERE id=?", (body.amountKzt, order_id))
        updated = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        db.commit()
    return row_to_order(updated)


@app.post("/v1/orders/{order_id}/accept", response_model=OrderOut)
def accept_order(order_id: str, x_dev_user_id: str | None = Header(default=None)):
    driver_id = dev_identity(x_dev_user_id)
    with _LOCK, connection() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if row is None:
            db.rollback()
            raise HTTPException(404, "Заявка не найдена")
        if row["passenger_id"] == driver_id:
            db.rollback()
            raise HTTPException(403, "Нельзя принять собственную заявку")
        active = db.execute(
            "SELECT id FROM orders WHERE driver_id=? AND status IN ('accepted','driverArriving','inProgress') LIMIT 1",
            (driver_id,),
        ).fetchone()
        if active is not None:
            db.rollback()
            raise HTTPException(409, "Сначала завершите текущий заказ")
        if row["status"] != "searching":
            db.rollback()
            raise HTTPException(409, "Заявка уже принята или закрыта")
        db.execute(
            "UPDATE orders SET driver_id=?, status='accepted' WHERE id=? AND status='searching'",
            (driver_id, order_id),
        )
        updated = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        db.commit()
    return row_to_order(updated)

@app.patch("/v1/orders/{order_id}/status", response_model=OrderOut)
def update_status(order_id: str, body: StatusUpdate, x_dev_user_id: str | None = Header(default=None)):
    actor = dev_identity(x_dev_user_id)
    with _LOCK, connection() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if row is None:
            db.rollback()
            raise HTTPException(404, "Заявка не найдена")
        is_passenger = row["passenger_id"] == actor
        is_driver = row["driver_id"] == actor
        if not is_driver and not is_passenger:
            db.rollback()
            raise HTTPException(403, "Нет доступа к этой заявке")
        if is_passenger:
            # Passengers may cancel before the trip starts, but cannot advance
            # the driver's workflow or mark a trip completed.
            allowed = {"cancelled"} if row["status"] in {"searching", "accepted", "driverArriving"} else set()
        else:
            allowed = ALLOWED_TRANSITIONS.get(row["status"], set())
        if body.status not in allowed:
            db.rollback()
            raise HTTPException(409, "Недопустимый переход статуса")
        db.execute("UPDATE orders SET status=? WHERE id=?", (body.status, order_id))
        updated = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        db.commit()
    return row_to_order(updated)

@app.get("/v1/driver/orders/active", response_model=OrderOut | None)
def active_driver_order(x_dev_user_id: str | None = Header(default=None)):
    driver_id = dev_identity(x_dev_user_id)
    with connection() as db:
        row = db.execute(
            "SELECT * FROM orders WHERE driver_id=? AND status IN ('accepted','driverArriving','inProgress') ORDER BY created_at LIMIT 1",
            (driver_id,),
        ).fetchone()
    return row_to_order(row) if row is not None else None


@app.patch("/v1/driver/orders/{order_id}/location", response_model=OrderOut)
def update_driver_location(
    order_id: str,
    body: DriverLocationUpdate,
    x_dev_user_id: str | None = Header(default=None),
):
    driver_id = dev_identity(x_dev_user_id)
    with _LOCK, connection() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if row is None:
            db.rollback()
            raise HTTPException(404, "Заявка не найдена")
        if row["driver_id"] != driver_id:
            db.rollback()
            raise HTTPException(403, "Только назначенный водитель может отправлять координаты")
        if row["status"] not in {"accepted", "driverArriving", "inProgress"}:
            db.rollback()
            raise HTTPException(409, "Заказ не активен")
        db.execute(
            "UPDATE orders SET driver_lat=?, driver_lon=?, driver_bearing=? WHERE id=?",
            (body.latitude, body.longitude, body.bearing % 360, order_id),
        )
        updated = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        db.commit()
    return row_to_order(updated)


@app.get("/v1/orders/{order_id}", response_model=OrderOut)
def get_order(order_id: str, x_dev_user_id: str | None = Header(default=None)):
    actor = dev_identity(x_dev_user_id)
    with connection() as db:
        row = db.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
    if row is None:
        raise HTTPException(404, "Заявка не найдена")
    if actor not in (row["passenger_id"], row["driver_id"]):
        raise HTTPException(403, "Нет доступа к этой заявке")
    return row_to_order(row)
