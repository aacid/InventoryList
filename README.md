<img src="Media/Logo.png" width="112" alt="InventoryList backpack with a three-row list">

# InventoryList for WoW Forever

See every stack in your bags as a row in one searchable list. Sort by vendor
value before a trip to the merchant, find gear by item level, or group potions
and crafting supplies so you can find them again after your next run.

## Installation

Download the **InventoryList ZIP** attached to a [release](https://github.com/aacid/InventoryList/releases).
Extract it into `World of Warcraft\_forever_\Interface\AddOns\`.
Check that `InventoryList\InventoryList.toc` sits directly inside AddOns.

## Getting started

Restart Forever and enable InventoryList on the character selection screen.
Open your bags or type /il. Drag the title to move the window.
Drag the bottom-right corner to resize it. Each character keeps their own window size.

- Search matches words across names, types, equipment slots and tooltips.
- Click a column twice to reverse the sort.
- Vendor shows the sell price for the whole stack in gold, silver and copper.
  A dash means no sell price is available. Click Vendor to see the most valuable stacks first.
- Scroll with the mouse wheel.
- Drag equipped gear from the Character window to highlight InventoryList.
  Drop anywhere on the highlighted window to use a free general-purpose bag
  slot.
  Ordinary bag drags still swap items on individual rows.
- Hover for the item tooltip. Left-click to pick up or swap, right-click to use
  or equip. Right-click at a merchant to sell. Combat use follows the same
  item restrictions as Blizzard bags.
- /il native restores Blizzard bags for tasks like splitting stacks, accessing
  empty slots or troubleshooting an item interaction.
  /il list returns to the list. Preferences are saved per character.

## Search expressions

Click Help beside Search to see fields, keywords and examples while typing.
Click Help again or Close to return to the full list.

Use spaces or `&` for AND, `|` for OR, and `!` for NOT. NOT takes priority,
then AND, then OR. Parentheses override this order.

- `(armor | weapon) & !junk` finds non-grey armor and weapons.
- `gear & (rare | epic) & 20-40` selects equipment by quality and item level.
- `boe & head` looks for unbound bind-on-equip head items.
- `potion & stack:>5` finds potions or elixirs in stacks of five or more.
- `name:healing & !tooltip:mana` limits where each word is matched.
- `id:6948` matches an exact item ID. A bare number like `25` means item level.

Both < and > include the boundary, as do ranges. Numeric fields are
`ilvl:`, `req:` (required level), `stack:`, and `id:`. Other fields include
`type:`, `subtype:`, `slot:` and `quality:`. Use localized text for tooltip
and equipment slot searches. Junk means poor quality. Reagent includes
trade goods. Addon-specific tags and collection tracking are unsupported.

## Group setup and sharing

The first time you open InventoryList on a character without groups, choose
**Start from scratch** for a flat list or **Auction House groups** to preview
editable categories such as Weapons, Armor and Trade Goods. These match by
numeric item class, so `class:2` finds weapons in any client language.
Open **Group setup** beside the window title to revisit these options.

To share your saved groups, choose **Group setup** → **Export saved groups**
and press Ctrl+C. On the other character, paste the code with Ctrl+V into
the Group setup field and click **Preview import**. The code includes order,
names, queries, item inclusions and exclusions, and folded states. Sharing
supports up to 200 groups and 100,000 characters per code.

**Save all** replaces the current groups. **Cancel** keeps them. Starting
from scratch with existing groups also requires saving the empty list.

## Categories

New categories use the full search syntax. Existing categories retain their original word and ID matching.

Type a category name in the field beside + Add. Leave Search empty for a
manual category, or search for something like "potion" before pressing + Add
to automatically include current and future matches. Use localized item terms.

Click **Edit Groups** to rename groups, edit queries and change item IDs.
Choose **From bags** beside a group's Item IDs. The picker follows the saved
group order and inventory sort, with all nonempty sections expanded. Each ID
appears once, in the first section containing a matching stack.
Click or Alt+click an item
to include every stack, replacing any exclusion. Click again to remove the
override and let the query decide. Choose **Done**, then **Save all**.
Enter IDs separated by spaces. For example, `6948 -123` includes every stack
of item 6948 and excludes item 123. Remove an ID to let the query decide.
Each preview shows matching bag stacks after overrides, including stacks
also matched by earlier groups. Editing a legacy query switches it to the
current search syntax.

Click **Save all** to commit changes. Cancel or close the inventory to discard
drafts. Delete then Confirm marks a group for removal when you save.

## Group order

Use Up and Down in **Edit Groups** to change priority, then click Save all.
Use Expand all or Collapse all to change every group, including Ungrouped.
Click a heading to toggle one section. Search temporarily expands matching
sections and disables both buttons.

Each stack appears once, in the first matching group. Move a specific rule above a broader rule to
give it priority. Ungrouped stays at the bottom for unmatched items. Sorting
a column changes the order within each section.

## In-game checks

1. Open and close with the backpack key, all-bags key and backpack icon.
2. Compare slot totals, colors and stack counts against /il native, then /il list.
3. Check that stacks show 2x or 10x before the icon and singles have no count.
   Filter, reverse Quality sorting, and check a tooltip after scrolling.
4. Create a category, change membership, click Save all and /reload to check saving.
5. Loot an item and verify updates. Test pickup and return outside combat.
6. Away from a merchant, right-click food and then a Hearthstone. Check
   that the correct action starts after sorting or scrolling the list.
7. At a merchant, sell one low-value item and check Buyback. Scroll and
   verify that the tooltip still identifies the stack under the pointer.
8. During combat, open the list, filter and use an eligible item such as
   a healing potion while injured. Check live bag matches in Edit Groups.

## License

Copyright (c) 2026 [aacid](https://github.com/aacid/). Released under the [MIT License](LICENSE).
