import pytest
from fastapi.testclient import TestClient
from app.main import app

@pytest.fixture
def client(tmp_path, monkeypatch):
    # Re-importing module would be needed to change DB_PATH after import;
    # use the isolated in-memory temp file via direct module patch and init.
    import app.main as api
    monkeypatch.setattr(api, "DB_PATH", tmp_path / "test.sqlite3")
    api.init_db()
    return TestClient(app)

HEAD_P = {"X-Dev-User-Id": "passenger-1"}
HEAD_D = {"X-Dev-User-Id": "driver-1"}
ORDER = {
    "service": "cityTaxi",
    "pickup": {"latitude": 42.3154, "longitude": 69.5869, "address": "Шымкент"},
    "destination": {"latitude": 42.32, "longitude": 69.60, "address": "Центр"},
    "vehicleClass": "Эконом"
}

def test_create_order_and_driver_accepts_once(client):
    created = client.post("/v1/orders", json=ORDER, headers=HEAD_P)
    assert created.status_code == 201
    order_id = created.json()["id"]
    client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": ["cityTaxi"]},
        headers=HEAD_D,
    )
    available = client.get(
        "/v1/driver/orders/available?services=cityTaxi", headers=HEAD_D
    )
    assert len(available.json()) == 1
    assert available.json()[0]['priceKzt'] == 250
    boosted = client.post(f"/v1/orders/{order_id}/boost", json={"amountKzt": 250}, headers=HEAD_P)
    assert boosted.status_code == 200
    assert boosted.json()['priceKzt'] == 500
    assert boosted.json()['boostCount'] == 1
    assert client.get("/v1/driver/orders/available?services=cityTaxi", headers=HEAD_D).json()[0]['priceKzt'] == 500
    accepted = client.post(f"/v1/orders/{order_id}/accept", headers=HEAD_D)
    assert accepted.status_code == 200
    assert accepted.json()["driverId"] == "driver-1"
    assert accepted.json()["status"] == "accepted"
    second = client.post(f"/v1/orders/{order_id}/accept", headers={"X-Dev-User-Id": "driver-2"})
    assert second.status_code == 409

def test_create_order_with_one_intermediate_stop(client):
    stop = {"latitude": 42.318, "longitude": 69.595, "address": "Промежуточная точка"}
    created = client.post(
        "/v1/orders", json={**ORDER, "stops": [stop]}, headers=HEAD_P
    )
    assert created.status_code == 201
    assert created.json()["stops"] == [stop]
    restored = client.get(
        f"/v1/orders/{created.json()['id']}", headers=HEAD_P
    )
    assert restored.status_code == 200
    assert restored.json()["stops"] == [stop]


def test_rejects_more_than_one_intermediate_stop(client):
    stop = {"latitude": 42.318, "longitude": 69.595}
    response = client.post(
        "/v1/orders", json={**ORDER, "stops": [stop, stop]}, headers=HEAD_P
    )
    assert response.status_code == 422


def test_rejects_stop_matching_pickup_or_destination(client):
    response = client.post(
        "/v1/orders", json={**ORDER, "stops": [ORDER["pickup"]]}, headers=HEAD_P
    )
    assert response.status_code == 422


def test_rejects_same_points(client):
    bad = {**ORDER, "destination": ORDER["pickup"]}
    response = client.post("/v1/orders", json=bad, headers=HEAD_P)
    assert response.status_code == 422

def test_rejects_missing_city_vehicle_class(client):
    bad = {key: value for key, value in ORDER.items() if key != "vehicleClass"}
    response = client.post("/v1/orders", json=bad, headers=HEAD_P)
    assert response.status_code == 422

def test_status_transition_and_access_control(client):
    order_id = client.post("/v1/orders", json=ORDER, headers=HEAD_P).json()["id"]
    client.post(f"/v1/orders/{order_id}/accept", headers=HEAD_D)
    forbidden = client.patch(
        f"/v1/orders/{order_id}/status",
        json={"status": "completed"},
        headers=HEAD_P,
    )
    assert forbidden.status_code == 409
    arriving = client.patch(
        f"/v1/orders/{order_id}/status",
        json={"status": "driverArriving"},
        headers=HEAD_D,
    )
    assert arriving.status_code == 200


def test_passenger_can_cancel_but_cannot_advance_driver_status(client):
    order_id = client.post("/v1/orders", json=ORDER, headers=HEAD_P).json()["id"]
    client.post(f"/v1/orders/{order_id}/accept", headers=HEAD_D)
    denied = client.patch(
        f"/v1/orders/{order_id}/status",
        json={"status": "driverArriving"},
        headers=HEAD_P,
    )
    assert denied.status_code == 409
    cancelled = client.patch(
        f"/v1/orders/{order_id}/status",
        json={"status": "cancelled"},
        headers=HEAD_P,
    )
    assert cancelled.status_code == 200
    assert cancelled.json()["status"] == "cancelled"


def test_unrelated_user_cannot_read_order(client):
    order_id = client.post("/v1/orders", json=ORDER, headers=HEAD_P).json()["id"]
    response = client.get(
        f"/v1/orders/{order_id}",
        headers={"X-Dev-User-Id": "someone-else"},
    )
    assert response.status_code == 403


def test_driver_cannot_accept_own_order_or_see_it_in_available_feed(client):
    own_order = client.post("/v1/orders", json=ORDER, headers=HEAD_D).json()["id"]
    client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": ["cityTaxi"]},
        headers=HEAD_D,
    )
    available = client.get(
        "/v1/driver/orders/available?services=cityTaxi", headers=HEAD_D
    )
    assert available.status_code == 200
    assert all(order["id"] != own_order for order in available.json())
    response = client.post(f"/v1/orders/{own_order}/accept", headers=HEAD_D)
    assert response.status_code == 403


def test_driver_can_restore_active_order_and_cannot_accept_another(client):
    first_id = client.post("/v1/orders", json=ORDER, headers=HEAD_P).json()["id"]
    second_id = client.post(
        "/v1/orders",
        json={**ORDER, "destination": {"latitude": 42.33, "longitude": 69.62}},
        headers={"X-Dev-User-Id": "passenger-2"},
    ).json()["id"]
    accepted = client.post(f"/v1/orders/{first_id}/accept", headers=HEAD_D)
    assert accepted.status_code == 200

    active = client.get("/v1/driver/orders/active", headers=HEAD_D)
    assert active.status_code == 200
    assert active.json()["id"] == first_id

    rejected = client.post(f"/v1/orders/{second_id}/accept", headers=HEAD_D)
    assert rejected.status_code == 409
    assert rejected.json()["detail"] == "Сначала завершите текущий заказ"

    advanced = client.patch(
        f"/v1/orders/{first_id}/status",
        json={"status": "completed"},
        headers=HEAD_D,
    )
    assert advanced.status_code == 409  # must progress through trip states first
    client.patch(
        f"/v1/orders/{first_id}/status",
        json={"status": "driverArriving"},
        headers=HEAD_D,
    )
    client.patch(
        f"/v1/orders/{first_id}/status",
        json={"status": "inProgress"},
        headers=HEAD_D,
    )
    client.patch(
        f"/v1/orders/{first_id}/status",
        json={"status": "completed"},
        headers=HEAD_D,
    )
    empty = client.get("/v1/driver/orders/active", headers=HEAD_D)
    assert empty.status_code == 200
    assert empty.json() is None



@pytest.mark.parametrize(
    ("service", "note"),
    [
        ("parcel", "Коробка с документами"),
        ("towTruck", "Toyota Camry, не заводится"),
        ("mobileTire", "Колёса R16, прокол"),
    ],
)
def test_assistance_services_require_details(client, service, note):
    missing = client.post(
        "/v1/orders",
        json={**ORDER, "service": service, "vehicleClass": None, "note": "   "},
        headers=HEAD_P,
    )
    assert missing.status_code == 422

    valid = client.post(
        "/v1/orders",
        json={**ORDER, "service": service, "vehicleClass": None, "note": note},
        headers=HEAD_P,
    )
    assert valid.status_code == 201



def test_driver_presence_requires_services_and_persists_state(client):
    missing = client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": []},
        headers=HEAD_D,
    )
    assert missing.status_code == 422

    online = client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": ["cityTaxi", "parcel"]},
        headers=HEAD_D,
    )
    assert online.status_code == 200
    assert online.json()["isOnline"] is True
    assert online.json()["services"] == ["cityTaxi", "parcel"]

    offline = client.put(
        "/v1/driver/presence",
        json={"isOnline": False, "services": []},
        headers=HEAD_D,
    )
    assert offline.status_code == 200
    assert offline.json()["isOnline"] is False



def test_available_feed_requires_online_presence_and_respects_server_services(client):
    city_order = client.post("/v1/orders", json=ORDER, headers=HEAD_P).json()["id"]
    parcel_order = client.post(
        "/v1/orders",
        json={**ORDER, "service": "parcel", "vehicleClass": None, "note": "Документы"},
        headers={"X-Dev-User-Id": "passenger-2"},
    ).json()["id"]

    # A driver without a published online presence receives no work.
    offline = client.get(
        "/v1/driver/orders/available?services=cityTaxi&services=parcel",
        headers=HEAD_D,
    )
    assert offline.status_code == 200
    assert offline.json() == []

    client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": ["cityTaxi"]},
        headers=HEAD_D,
    )
    # Asking for additional services cannot bypass the server-side selection.
    available = client.get(
        "/v1/driver/orders/available?services=cityTaxi&services=parcel",
        headers=HEAD_D,
    )
    assert available.status_code == 200
    assert [order["id"] for order in available.json()] == [city_order]
    assert parcel_order not in [order["id"] for order in available.json()]

    client.put(
        "/v1/driver/presence",
        json={"isOnline": False, "services": []},
        headers=HEAD_D,
    )
    offline_again = client.get(
        "/v1/driver/orders/available?services=cityTaxi",
        headers=HEAD_D,
    )
    assert offline_again.status_code == 200
    assert offline_again.json() == []



def test_driver_cannot_go_offline_while_trip_is_active(client):
    order_id = client.post("/v1/orders", json=ORDER, headers=HEAD_P).json()["id"]
    online = client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": ["cityTaxi"]},
        headers=HEAD_D,
    )
    assert online.status_code == 200
    accepted = client.post(f"/v1/orders/{order_id}/accept", headers=HEAD_D)
    assert accepted.status_code == 200

    offline = client.put(
        "/v1/driver/presence",
        json={"isOnline": False, "services": []},
        headers=HEAD_D,
    )
    assert offline.status_code == 409
    assert offline.json()["detail"] == "Завершите текущий заказ перед отключением от линии"

    active = client.get("/v1/driver/orders/active", headers=HEAD_D)
    assert active.status_code == 200
    assert active.json()["id"] == order_id


def test_intercity_parcel_appears_in_intercity_feed_not_local_parcel(client):
    intercity_parcel = client.post(
        "/v1/orders",
        json={
            **ORDER,
            "service": "intercityParcel",
            "vehicleClass": None,
            "note": "МЕЖГОРОД • ПОСЫЛКА; коробка, 4 кг",
            "priceKzt": 4500,
        },
        headers=HEAD_P,
    )
    assert intercity_parcel.status_code == 201
    local_parcel = client.post(
        "/v1/orders",
        json={**ORDER, "service": "parcel", "vehicleClass": None, "note": "Документы"},
        headers={"X-Dev-User-Id": "passenger-2"},
    )
    assert local_parcel.status_code == 201

    client.put(
        "/v1/driver/presence",
        json={"isOnline": True, "services": ["intercity"]},
        headers=HEAD_D,
    )
    feed = client.get(
        "/v1/driver/orders/available?services=intercity",
        headers=HEAD_D,
    )
    assert feed.status_code == 200
    ids = [item["id"] for item in feed.json()]
    assert intercity_parcel.json()["id"] in ids
    assert local_parcel.json()["id"] not in ids


def test_admin_can_pause_intercity_parcels_and_view_history(client, monkeypatch):
    monkeypatch.setenv("BAKE_TAXI_ADMIN_IDS", "owner-1")
    admin_headers = {"X-Dev-User-Id": "owner-1"}
    order = client.post(
        "/v1/orders",
        json={
            **ORDER,
            "service": "intercityParcel",
            "vehicleClass": None,
            "note": "МЕЖГОРОД • ПОСЫЛКА; документы, 1 кг",
            "priceKzt": 3000,
        },
        headers=HEAD_P,
    )
    assert order.status_code == 201

    listed = client.get("/v1/admin/parcels", headers=admin_headers)
    assert listed.status_code == 200
    assert any(item["id"] == order.json()["id"] for item in listed.json())

    paused = client.put(
        "/v1/admin/services/parcel",
        json={"enabled": False},
        headers=admin_headers,
    )
    assert paused.status_code == 200
    assert paused.json()["parcelEnabled"] is False
    assert client.get("/v1/config/services").json()["parcelEnabled"] is False

    blocked = client.post(
        "/v1/orders",
        json={
            **ORDER,
            "service": "intercityParcel",
            "vehicleClass": None,
            "note": "Коробка",
            "priceKzt": 2500,
        },
        headers=HEAD_P,
    )
    assert blocked.status_code == 409

    forbidden = client.put(
        "/v1/admin/services/parcel",
        json={"enabled": True},
        headers={"X-Dev-User-Id": "not-admin"},
    )
    assert forbidden.status_code == 403
