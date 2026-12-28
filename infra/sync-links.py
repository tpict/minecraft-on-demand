"""Reconcile Terraform links before Floodgate opens its SQLite database."""
import json
import sqlite3
import sys
from uuid import UUID


def sync(db, links):
    with db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS LinkedPlayers "
                   "(bedrockId string, javaUniqueId string, javaUsername string)")
        db.execute("CREATE TABLE IF NOT EXISTS TerraformLinks "
                   "(bedrockId TEXT PRIMARY KEY, javaUniqueId TEXT UNIQUE)")
        db.execute("DELETE FROM LinkedPlayers WHERE (bedrockId, javaUniqueId) "
                   "IN (SELECT bedrockId, javaUniqueId FROM TerraformLinks)")
        db.execute("DELETE FROM TerraformLinks")
        for xuid, player in links.items():
            pair = (str(UUID(int=int(xuid, 16))), str(UUID(player["uuid"])))
            rows = db.execute("SELECT bedrockId, javaUniqueId FROM LinkedPlayers "
                              "WHERE bedrockId = ? OR javaUniqueId = ?", pair).fetchall()
            if rows and rows != [pair]:
                raise ValueError(f"Conflicting Floodgate link for {xuid} or {player['name']}")
            if not rows:
                db.execute("INSERT INTO LinkedPlayers (bedrockId, javaUniqueId, javaUsername) "
                           "VALUES (?, ?, ?)", (*pair, player["name"]))
            db.execute("INSERT INTO TerraformLinks VALUES (?, ?)", pair)


if __name__ == "__main__":
    sync(sqlite3.connect("/srv/minecraft/config/floodgate/linked-players.db"), json.loads(sys.argv[1]))
