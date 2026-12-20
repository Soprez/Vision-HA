"""La dernière capture d'écran du dépannage à distance (depannage.py, 2.5.12.35).

Une seule entité, rattachée à l'appareil « Vision », cachée par défaut : elle ne sert qu'à lire la capture qu'un
administrateur vient de demander (pc_parental.depannage_capture), par exemple depuis le MCP de Home Assistant.
L'image n'existe qu'en mémoire : rien n'est écrit sur le disque, rien n'est enregistré dans l'historique. Elle
disparaît à la fermeture de la session de dépannage de son appareil, ou au bout de 15 minutes.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any

from homeassistant.components.image import ImageEntity
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.entity_platform import AddEntitiesCallback
from homeassistant.util import dt as dt_util

from .const import DOMAIN
from .coordinator import PcParentalCoordinator
from .entity import HubEntity


async def async_setup_entry(
    hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback
) -> None:
    coordinator: PcParentalCoordinator = hass.data[DOMAIN][entry.entry_id]
    async_add_entities([CaptureDepannage(coordinator)])


class CaptureDepannage(HubEntity, ImageEntity):
    """La capture d'écran la plus récente du dépannage, tous appareils confondus."""

    _attr_translation_key = "capture_depannage"
    _attr_icon = "mdi:monitor-screenshot"
    _attr_content_type = "image/jpeg"

    def __init__(self, coordinator: PcParentalCoordinator) -> None:
        HubEntity.__init__(self, coordinator)
        ImageEntity.__init__(self, coordinator.hass)
        from .depannage import UNIQUE_ID_CAPTURE

        self._attr_unique_id = UNIQUE_ID_CAPTURE

    # Cachée partout : elle n'a pas sa place sur un tableau de bord.
    @property
    def entity_registry_visible_default(self) -> bool:
        return False

    def _gestion(self) -> Any:
        from . import depannage

        return depannage.gestion(self.hass)

    def _capture(self) -> dict[str, Any] | None:
        g = self._gestion()
        return g.derniere_capture() if g is not None else None

    async def async_added_to_hass(self) -> None:
        await super().async_added_to_hass()
        if (g := self._gestion()) is not None:
            self.async_on_remove(g.ecouter(self._capture_changee))

    @callback
    def _capture_changee(self) -> None:
        self.async_write_ha_state()

    @property
    def image_last_updated(self) -> datetime | None:  # type: ignore[override]
        capture = self._capture()
        return dt_util.utc_from_timestamp(capture["quand"]) if capture else None

    @property
    def extra_state_attributes(self) -> dict[str, Any]:
        capture = self._capture()
        if capture is None:
            return {}
        return {"appareil": capture["appareil"], "commande": capture["id"],
                "largeur": capture["largeur"], "hauteur": capture["hauteur"]}

    async def async_image(self) -> bytes | None:
        capture = self._capture()
        return capture["octets"] if capture else None
