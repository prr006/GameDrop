"""GameDrop cloud giveaway engine.

Discovers limited-time free-to-keep PC game giveaways (Epic Games Store,
Steam, GOG, with GG.deals as a discovery source), qualifies and verifies
them against official store information, stores them in Supabase and
dispatches Firebase Cloud Messaging notifications.
"""

__version__ = "1.0.0"
