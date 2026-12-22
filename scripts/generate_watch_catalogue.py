#!/usr/bin/env python3
"""Generate Watch's offline name/identity catalog from the phone's source catalog.

No images are copied. Existing free-provider media references are preserved.
"""
import json
import re
from collections import defaultdict
from pathlib import Path


# Keep this deliberate allowlist in sync with ExerciseCatalogMetadata.swift.
equipment_families = [
    (['Barbell', 'Olympic Barbell'], 'Barbell', {'barbell', 'olympic barbell'}),
    (['EZ Barbell', 'EZ Bar', 'EZ Curl Bar'], 'EZ Bar',
     {'ez barbell', 'ez-curl-bar', 'ez bar', 'ez curl bar'}),
    (['Dumbbell'], 'Dumbbell', {'dumbbell'}),
    (['Cable'], 'Cable', {'cable'}),
    (['Kettlebell'], 'Kettlebell', {'kettlebell'}),
    (['Resistance Band', 'Band'], 'Band', {'band', 'resistance band', 'exercise band'}),
    (['Smith Machine', 'Smith'], 'Smith Machine', {'smith machine'}),
    (['Trap Bar'], 'Trap Bar', {'trap bar'}),
    (['Landmine'], 'Landmine', {'landmine'}),
]
equipment_prefixes = sorted(
    [(prefix, suffix, equipment)
     for prefixes, suffix, equipment in equipment_families for prefix in prefixes],
    key=lambda rule: len(rule[0]), reverse=True)


corrected_titles = {
    'Barbell Jm Bench Press': 'Barbell JM Bench Press',
    'Barbell Revers Wrist Curl V. 2': 'Barbell Reverse Wrist Curl V. 2',
    'Barbell Split Stance Rdl': 'Barbell Split Stance RDL',
    'Bodyweight Single Leg Rdl': 'Bodyweight Single Leg RDL',
    'Cable Cross-over Revers Fly': 'Cable Cross-over Reverse Fly',
    'Dumbbell Flat Flye Hold': 'Dumbbell Flat Fly Hold',
    'Dumbbell Incline 30 Degrees Flye Hold': 'Dumbbell Incline 30 Degrees Fly Hold',
    'Dumbbell Over Bench Revers Wrist Curl': 'Dumbbell Over Bench Reverse Wrist Curl',
    'Dumbbell Peacher Hammer Curl': 'Dumbbell Preacher Hammer Curl',
    'Dumbbell Rdl Death March': 'Dumbbell RDL Death March',
    'Dumbbell Rdl Stretch': 'Dumbbell RDL Stretch',
    'Dumbbell Rdl and Bent Over Row': 'Dumbbell RDL and Bent Over Row',
    'Dumbbell Rdl to Jump Shrug': 'Dumbbell RDL to Jump Shrug',
    'Dumbbell Revers Grip Biceps Curl': 'Dumbbell Reverse Grip Biceps Curl',
    'Dumbbell Seated Revers Grip Concentration Curl': 'Dumbbell Seated Reverse Grip Concentration Curl',
    'EZ Barbell Jm Bench Press': 'EZ Barbell JM Bench Press',
    'Ez-bar Biceps Curl (with Arm Blaster)': 'EZ-bar Biceps Curl (with Arm Blaster)',
    'Ez-bar Close-grip Bench Press': 'EZ-bar Close-grip Bench Press',
    'Ez-barbell Standing Wide Grip Biceps Curl': 'EZ-barbell Standing Wide Grip Biceps Curl',
    'Half Kneeling Pvc Pec Mobilization Stretch': 'Half Kneeling PVC Pec Mobilization Stretch',
    'Landmine Single Leg Landmine Rdl': 'Landmine Single Leg Landmine RDL',
    'Lever Multy Mode Rope Lat Pulldown': 'Lever Multi Mode Rope Lat Pulldown',
    'Pvc External Rotation': 'PVC External Rotation',
    'Pvc Front Rack Stretch': 'PVC Front Rack Stretch',
    'Pvc Good Morning': 'PVC Good Morning',
    'Pvc Hip Hinge': 'PVC Hip Hinge',
    'Pvc Overhead Squat': 'PVC Overhead Squat',
    'Pvc Pass Through': 'PVC Pass Through',
    'Roll Ball Iliospsoas': 'Roll Ball Iliopsoas',
    'Roller Seated Shoulder Flexor Depresor Retractor': 'Roller Seated Shoulder Flexor Depressor Retractor',
    'Roller Seated Single Leg Shoulder Flexor Depresor Retractor': 'Roller Seated Single Leg Shoulder Flexor Depressor Retractor',
    'Smith Jm Bench Press': 'Smith JM Bench Press',
    'Standing Hip Out Aductor Stretch': 'Standing Hip Out Adductor Stretch',
    'Trap Bar Split Stance Rdl': 'Trap Bar Split Stance RDL',
    'Warrior Ii Yoga Pose': 'Warrior II Yoga Pose',
    'Warrior Iii Pose': 'Warrior III Pose',
    'Warrior Pose Ii': 'Warrior Pose II',
    'Weighted Ball Reverse Hyperextension on Ghd': 'Weighted Ball Reverse Hyperextension on GHD',
}


def tidied(title):
    """Mirror ExerciseCatalogMetadata.tidied: upload notes, small letters in parentheses, misspellings."""
    title = corrected_titles.get(title, title)
    title = re.sub(r' V\. (\d)', r' (Version \1)', title, count=1)
    title = title.replace(' Pov)', ' View)')
    return re.sub(r'\((.)', lambda match: '(' + match[1].upper(), title)


def display_title(item):
    """Move only a verified equipment prefix, preserving source movement text."""
    title = item['title']
    if item['id'] >= 10000:
        return title
    for suffix in [' (male)', ' (female)']:
        if title.lower().endswith(suffix):
            title = title[:-len(suffix)]
            break
    if ':' in title:
        return title
    title = tidied(title)

    equipment = {key.lower() for key in item.get('equipment', [])}
    for prefix, suffix, accepted_equipment in equipment_prefixes:
        if equipment.isdisjoint(accepted_equipment):
            continue
        if title.lower().startswith(prefix.lower() + ' '):
            movement = title[len(prefix) + 1:]
            if movement:
                return f'{movement}: {suffix}'
    return title


root = Path(__file__).resolve().parents[1]
source = root / 'WorkoutDataKit/everkinetic-data'
legacy = json.loads((source / 'exercises.json').read_text())
updates = json.loads((source / 'opengym-text-templates.json').read_text())
by_id = {item['uuid']: item for item in legacy}
by_id.update({item['uuid']: item for item in updates})
for art in json.loads((source / 'legacy-art.json').read_text()):
    if not (by_id[art['uuid']].get('animation') or by_id[art['uuid']].get('image')):
        by_id[art['uuid']] = {**by_id[art['uuid']], 'image': art['image'], 'animation': art['animation']}
duplicates = {item['uuid'] for item in json.loads((source / 'catalog-duplicates.json').read_text())
               if item['uuid'] in by_id and item['keep'] in by_id}

reviewed_aliases = {}
for filename in ['hevy-template-aliases.json', 'hevy-aliases.json']:
    reviewed_aliases.update(json.loads((source / filename).read_text()))
aliases_by_id = defaultdict(set)
for alias, exercise_id in reviewed_aliases.items():
    aliases_by_id[exercise_id].add(alias)

proposed_titles = {item['uuid']: display_title(item) for item in by_id.values()}
title_groups = defaultdict(list)
for item in by_id.values():
    if item['id'] < 10000:
        title_groups[proposed_titles[item['uuid']].lower()].append(item)
collisions = {title: items for title, items in title_groups.items() if len(items) > 1}
for items in collisions.values():
    for item in items:
        proposed_titles[item['uuid']] = item['title']

# Retain the previous source-title ordering for equal display names.
source_order = sorted(by_id.values(), key=lambda item: item['title'].casefold())
result = []
for item in sorted(source_order, key=lambda item: proposed_titles[item['uuid']].casefold()):
    filename = item.get('animation') or item.get('image') or ''
    basename = Path(filename).stem
    media_id = basename.split('-', 1)[1] if '-' in basename and '/' not in filename else None
    entry = {'id': item['uuid'], 'name': proposed_titles[item['uuid']],
             'muscle': (item.get('primary') or [None])[0],
             'imageURL': f'https://static.exercisedb.dev/media/{media_id}.gif' if media_id else None}
    aliases = set(item.get('alias', [])) | aliases_by_id[item['uuid']]
    if entry['name'] != item['title']:
        aliases.add(item['title'])
    if aliases:
        entry['aliases'] = sorted(aliases)
    # Mirrors ExerciseCatalogMetadata.secondaryIDs; search on Watch still finds these.
    if item['uuid'] in duplicates or not (filename or item.get('pdf')):
        entry['listed'] = False
    result.append(entry)
destination = root / 'liteweight Watch Extension/WatchExerciseCatalog.json'
destination.write_text(json.dumps(result, ensure_ascii=False, separators=(',', ':')) + '\n')
assert len({entry['id'] for entry in result}) == len(result)
print(f'{len(result)} exercises; {destination.stat().st_size} bytes')
print(f"{sum(entry['name'] != by_id[entry['id']]['title'] for entry in result)} display titles changed")
for title, items in sorted(collisions.items()):
    print(f'Collision {title!r}: ' + '; '.join(
        f"{item['title']} ({item['uuid']})" for item in items))
