"""Answers common task requests immediately, without the language model.

Anything not clearly recognized returns None and goes to the model. Changes are
only ever returned as tool calls, which become previews the user must confirm.
"""
import datetime as dt
import re
from zoneinfo import ZoneInfo

DAYS = ('monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday')
# Desktop apps send these names. Using the region keeps reminders right when clocks change.
ZONES = {name: region for region, names in {
    'America/New_York': ('EST', 'EDT', 'Eastern Standard Time', 'Eastern Daylight Time'),
    'America/Chicago': ('CST', 'CDT', 'Central Standard Time', 'Central Daylight Time'),
    'America/Denver': ('MST', 'MDT', 'Mountain Standard Time', 'Mountain Daylight Time'),
    'America/Los_Angeles': ('PST', 'PDT', 'Pacific Standard Time', 'Pacific Daylight Time'),
}.items() for name in names}

PART = {'morning': 9, 'afternoon': 15, 'evening': 18, 'night': 20}
DAY = (r'(?P<day>today|tonight|tomorrow|(?:on |this )?(?:' + '|'.join(DAYS) + r'))'
       r'(?: (?P<part>morning|afternoon|evening|night))?')
TIME = (r'(?:at |@ ?)?(?P<clock>noon|midnight|\d{1,2}(?::\d{2})? ?[ap]\.?m\b\.?)'
        r'|(?:at |@ ?)(?P<bare>\d{1,2}(?::\d{2})?)')
SPAN = r'in (?P<count>\d{1,3}|an?|half an) (?P<unit>minute|min|hour|hr|day|week)s?'
WHEN = [SPAN, f'{DAY},? (?:{TIME})', f'(?:{TIME}),? {DAY}', DAY, TIME]
# "study for friday" or "pay rent by friday" is part of the task, not a reminder time.
NOT_WHEN = re.compile(r'\b(?:by|before|after|until|till|for|from|since|every|each|and|or|next|last|than|the|of)$', re.I)

# Words that start a second task in "buy milk and call mom", but rarely name a thing.
VERBS = ('buy|call|email|pay|pick|get|go|finish|submit|wash|take|send|read|write|make|print|bring|ask|'
         'cancel|renew|feed|fix|clean|pack|sign|register|study(?! (?:guide|group|room|session)s?)')
SPLIT = re.compile(r'(?:,? and(?: then)?(?: to)? |, (?:then )?(?:to )?)(?=(?:' + VERBS + r')\b)', re.I)

REMIND = re.compile(r"(?:remind me|don't (?:let me )?forget|remember)(?: (?:to|about))? (?P<rest>.+)", re.I)
REMIND_FIRST = re.compile(r'remind me (?P<when>.{2,40}?) (?:to|about) (?P<rest>.+)', re.I)
ADD = re.compile(r'(?:add|create|make)(?: me)?(?: an?| the)?(?: new)? (?:task|to-?do)(?: to| called| named| for)?:? (?P<rest>.+)'
                 r'|(?:new task|task|to-?do): ?(?P<rest2>.+)'
                 r'|add (?P<rest3>.+?) to (?:my|the) (?:tasks?|to-?dos?|list|task list|to-?do list)', re.I)
NEED = re.compile(r'(?:i )?(?:need to|have to|gotta|got to) (?P<rest>.+)', re.I)
NEED_HELP = re.compile(r'(?:know|see|figure|understand|ask you|find out|plan|decide|talk|think|be|have|organi[sz]e)\b', re.I)
DONE = re.compile(r"(?:i(?:'ve| have)? )?(?:just |already )?(?:finished|completed)(?: with)? (?P<name>.+)"
                  r"|i(?:'ve)? (?:just |already )?did (?P<name2>.+)"
                  r"|(?:i'm |i am )?done with (?P<name3>.+)"
                  r'|(?:mark|set) (?P<name4>.+?) (?:as )?(?:done|complete|completed|finished)'
                  r'|(?:check|tick|cross) off (?P<name5>.+)|complete (?P<name6>.+)'
                  r'|(?P<name7>.+) is (?:done|finished|complete|completed)', re.I)
DELETE = re.compile(r'(?:delete|remove|get rid of) (?P<name>.+)', re.I)
PRIORITY = re.compile(r"(?:make|set|change) (?P<name>.+?)(?:'s)? priority (?:to )?(?P<level>high|normal|low)"
                      r'|(?:make|set|mark|change) (?P<name2>.+?)(?: to| as)? (?P<level2>high|normal|low)(?: priority)?', re.I)
TODAY = re.compile(r"(?:what(?:'s| is| do i have| are my tasks)|show me what(?:'s| is)|anything)(?: due| to do| on| happening)*(?: for)? today", re.I)
TOMORROW = re.compile(TODAY.pattern.replace('today', 'tomorrow'), re.I)
LIST = re.compile(r"(?:show|list|see|what are)(?: me)?(?: all)?(?: of)? my (?:open )?(?:tasks|to-?dos|list|task list)"
                  r"|what(?:'s| is) (?:on my (?:list|plate)|left(?: to do)?)|what do i have(?: left)? to do", re.I)
FIRST = re.compile(r'what (?:should|do) i (?:do|work on|start(?: with)?|focus on)(?: first| next| now)?'
                   r"|what(?:'s| is) (?:next|most important|first)", re.I)
SPAN_OF_DAYS = r"(?: (?:on |for |in |over )?(?P<range>today|tonight|tomorrow|this week|next week|the next (?:week|two weeks)))?"
BUSY = re.compile(r"(?:when am i|am i) (?P<state>busy|free|available)(?: next)?" + SPAN_OF_DAYS +
                  r"|(?:what(?:'s| is)|show me|check)(?: on)? my (?:google )?(?:calendar|schedule)" + SPAN_OF_DAYS.replace('<range>', '<range2>'), re.I)
WORK = re.compile(r"(?:when do i|do i)(?: have(?: to| a| my)?)? (?P<what>work|shifts?|class(?:es)?|meetings?)(?: next)?" + SPAN_OF_DAYS +
                  r"|(?:when(?:'s| is| are)|what(?:'s| is| are)) my (?:next )?(?P<what2>work|shifts?|class(?:es)?|meetings?)(?: schedule| hours| times?)?" + SPAN_OF_DAYS.replace('<range>', '<range2>'), re.I)
THANKS = re.compile(r'(?:ok(?:ay)?,? )?(?:thanks|thank you|thx|ty)(?:,? (?:so much|a lot|halo|that helps|that helped))*', re.I)
VAGUE = re.compile(r'(?:it|that|this|them|those|these|one|everything|all|both|all (?:of )?.+|every .+|both .+|something|stuff)', re.I)
DONE_VERB = 'mark as done'
FILLER = frozenset('the a an my task tasks one to do with for of on in and'.split())


def local_now(local_time, zone):
    """The user's own clock: a named region if known, otherwise the offset they sent."""
    try:
        now = dt.datetime.fromisoformat((local_time or '').replace('Z', '+00:00'))
    except ValueError:
        now = dt.datetime.now(dt.timezone.utc)
    if now.tzinfo is None:
        now = now.replace(tzinfo=dt.timezone.utc)
    try:
        return now.astimezone(ZoneInfo(ZONES.get(zone, zone)))
    except (KeyError, ValueError, OSError):
        return now


def clock(match, part):
    """Hour and minute from a WHEN match, or None if it is not a real time."""
    word = (match.get('clock') or match.get('bare') or '').lower().replace('.', '')
    if word in ('noon', 'midnight'):
        return (12 if word == 'noon' else 0), 0
    found = re.fullmatch(r'(\d{1,2})(?::(\d{2}))? ?([ap]m)?', word)
    if not found:
        return None
    hour, minute, half = int(found[1]), int(found[2] or 0), found[3]
    if minute > 59 or hour > 23 or (half and not 1 <= hour <= 12):
        return None
    if half:
        hour = hour % 12 + (12 if half == 'pm' else 0)
    elif part in ('afternoon', 'evening', 'night') and hour < 12:
        hour += 12
    elif part != 'morning' and 1 <= hour <= 7:
        hour += 12  # "at 5" means the afternoon unless they say morning.
    return hour, minute


def moment(match, now):
    """The reminder time a WHEN match describes, or None if it is invalid or has passed."""
    match = match.groupdict()
    if match.get('unit'):
        count = {'a': 1, 'an': 1, 'half an': .5}.get(match['count'].lower()) or int(match['count'])
        unit = {'min': 'minute', 'hr': 'hour'}.get(match['unit'].lower(), match['unit'].lower())
        if unit in ('day', 'week'):
            if count != int(count):
                return None
            return now + dt.timedelta(**{unit + 's': int(count)})  # Same clock time on that day.
        return (now.astimezone(dt.timezone.utc) + dt.timedelta(**{unit + 's': count})).astimezone(now.tzinfo)
    day = (match.get('day') or '').lower().split(' ')[-1]
    part = 'night' if day == 'tonight' else (match.get('part') or '').lower()
    given = match.get('clock') or match.get('bare')
    time = clock(match, part) if given else (PART.get(part, 9), 0)
    if time is None:
        return None
    result = now.replace(hour=time[0], minute=time[1], second=0, microsecond=0)
    if day in DAYS:
        result += dt.timedelta(days=(DAYS.index(day) - now.weekday()) % 7 or 7)
    elif day == 'tomorrow' or (not day and result <= now):
        result += dt.timedelta(days=1)
    if day in ('today', 'tonight') and time == (0, 0):
        result += dt.timedelta(days=1)  # Midnight tonight starts tomorrow.
    return result if result > now else None


def split_when(rest, now):
    """Separate a reminder time from the end of the text: (text, time or None, understood)."""
    for pattern in WHEN:
        for found in re.finditer(r'(?:^|(?<=[\s,]))(?:' + pattern + r')$', rest, re.I):
            before = rest[:found.start()].rstrip(' ,')
            if not before or NOT_WHEN.search(before):
                return rest, None
            time = moment(found, now)
            return (before, time) if time else (rest, None)
    return rest, None


def words(value):
    result = set()
    for word in re.findall(r'[a-z0-9]+', value.lower()):
        for ending in ('ing', 'ed', 's'):
            if word.endswith(ending) and len(word) - len(ending) >= 3:
                word = word[:-len(ending)]
                break
        result.add(word[:-1] if word.endswith('e') and len(word) > 3 else word)
    return result - FILLER or result


def matching(name, tasks):
    """Tasks the name could mean. An exact title wins over partial matches."""
    plain = re.sub(r"^(?:the|my) |(?: task| one)$", '', name.strip(' "\''), flags=re.I).strip(' "\'')
    exact = [t for t in tasks if t['title'].strip().lower() in (name.strip().lower(), plain.lower())]
    if exact:
        return exact
    wanted = words(plain)
    return [t for t in tasks if wanted and wanted <= words(t['title'])]


def spoken(value, now):
    day = {0: 'today', 1: 'tomorrow'}.get((value.date() - now.date()).days) or f'{value:%A, %B} {value.day}'
    return f'{day} at {hour(value)}'


def hour(value):
    return f"{value.hour % 12 or 12}:{value:%M} {'AM' if value.hour < 12 else 'PM'}"


def busy_times(busy, now):
    """One line per day, on the user's own clock. busy: (start, end) pairs with time zones."""
    days = {}
    for start, end in sorted((a.astimezone(now.tzinfo), b.astimezone(now.tzinfo)) for a, b in busy):
        if start.date() == end.date():
            shown = f'{hour(start)} to {hour(end)}'
        elif start.time() == end.time() == dt.time() and (end.date() - start.date()).days == 1:
            shown = 'all day'
        else:
            shown = f'{hour(start)} to {hour(end)} on {end:%A, %B} {end.day}'
        days.setdefault(start.date(), []).append(shown)
    return [f'{day:%A, %B} {day.day}: ' + ', '.join(times) for day, times in days.items()]


def calendar(found, busy, now):
    """Busy times for the days asked about. Event names are never available here."""
    asked, what = group(found, 'range').lower(), group(found, 'what').lower()
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    first, count = {'today': (0, 1), 'tonight': (0, 1), 'tomorrow': (1, 1), 'this week': (0, 7 - now.weekday()),
                    'next week': (7 - now.weekday(), 7), 'the next week': (0, 7)}.get(asked, (0, 15))
    start, end = midnight + dt.timedelta(days=first), midnight + dt.timedelta(days=first + count)
    lines = busy_times([(a, b) for a, b in busy if a < end and b > start], now)
    period = asked or 'the next two weeks'
    if not lines:
        return f'Your main Google calendar shows nothing for {period}.'
    answer = f'Your calendar is busy at these times ({period}):\n' + '\n'.join('• ' + line for line in lines)
    if what:
        answer += "\nI can't see event names, so I can't tell which of these are " + {'work': 'work', 'shift': 'shifts', 'class': 'classes', 'meeting': 'meetings'}.get(what, what) + '.'
    return answer


def when_due(task, now):
    times = []
    for key in ('remind_at', 'due_at'):
        try:
            value = dt.datetime.fromisoformat((task.get(key) or '').replace('Z', '+00:00'))
            times.append((value if value.tzinfo else value.replace(tzinfo=dt.timezone.utc)).astimezone(now.tzinfo))
        except ValueError:
            pass
    return min(times) if times else None


def listing(tasks, now, limit=10):
    lines = []
    for task in tasks[:limit]:
        due = when_due(task, now)
        notes = [spoken(due, now)] if due else []
        if task.get('priority') == 'high':
            notes.append('high priority')
        lines.append('• ' + task['title'] + (f" ({', '.join(notes)})" if notes else ''))
    if len(tasks) > limit:
        lines.append(f'…and {len(tasks) - limit} more.')
    return '\n'.join(lines)


def group(match, name):
    return next((v for k, v in match.groupdict().items() if k.startswith(name) and v), '').strip()


def create(rest, now, remind, when=None):
    priority = re.search(r',? (?:with |as |at )?(high|normal|low) priority$', rest, re.I)
    if priority:
        rest = rest[:priority.start()]
    if remind and when is None:
        rest, when = split_when(rest, now)
    titles = [re.sub(r'\s+', ' ', part).strip(' ,."') for part in SPLIT.split(rest)]
    if len(titles) > 10 or any(not t or len(t) > 200 or VAGUE.fullmatch(t) for t in titles):
        return None
    fields = {'priority': priority[1].lower() if priority else 'normal', 'description': ''}
    if when:
        fields['remind_at'] = when.isoformat()
    calls = [('create_task', {'fields': {'title': t[0].upper() + t[1:], **fields}}) for t in titles]
    answer = f"I'll add {'this task' if len(calls) == 1 else f'these {len(calls)} tasks'}"
    if when:
        answer += f' and remind you {spoken(when, now)}'
    answer += ' once you approve.'
    if remind and not when:
        answer += ' To get a reminder, set a time on the task after adding it.'
    return answer, calls


def change(name, tasks, now, call, verb):
    name = name.strip()
    if not name or VAGUE.fullmatch(name):
        return None
    found = matching(name, tasks)
    if not found:
        return f'I couldn\'t find a task matching "{name}", so nothing was changed.', []
    if len(found) > 1:
        return f'Which one do you mean? Send the request again with the full name.\n{listing(found, now)}', []
    if verb == DONE_VERB and found[0].get('repeat'):
        return f'"{found[0]["title"]}" repeats, so check it off in your task list. That also sets up the next one.', []
    return f'I\'ll {verb} "{found[0]["title"]}" once you approve.', [call(found[0]['id'])]


def handle(message, now, load_tasks, answering=False, busy=None):
    """(answer, [(tool name, arguments)]) or None to use the model.

    answering: the assistant just asked something, so "I have to ..." may be a reply to it.
    busy: (start, end) pairs from a connected calendar, or None.
    """
    message = message.replace('\u2019', "'").strip()
    if '\n' in message or len(message) > 300 or re.search(r'\b(?:description|because|instead|unless)\b|[.!?;] \S', message, re.I):
        return None
    message = re.sub(r'\s+', ' ', message).rstrip(' .!?')
    message = re.sub(r'^(?:hey |hi )?(?:halo,? )?(?:please |can you |could you |can you please |could you please )?', '', message, flags=re.I)
    message = re.sub(r',? please$', '', message, flags=re.I)

    if THANKS.fullmatch(message):
        return "You're welcome.", []

    found = BUSY.fullmatch(message)
    if found and busy is None:
        return 'Your calendar isn\'t connected on this device. Choose Connect Calendar above, then ask again.', []
    found = found or WORK.fullmatch(message)
    if found and busy is not None:
        return calendar(found, busy, now), []

    first = REMIND_FIRST.fullmatch(message)
    if first:
        for pattern in WHEN:
            found = re.fullmatch(pattern, first['when'], re.I)
            when = moment(found, now) if found else None
            if when:
                return create(first['rest'], now, True, when)
    found = REMIND.fullmatch(message)
    if found:
        return create(found['rest'], now, True)
    found = DELETE.fullmatch(message)
    if found and not re.search(r'\b(?:from|and)\b', found['name'], re.I):
        return change(found['name'], load_tasks(), now, lambda i: ('delete_task', {'task_id': i}), 'delete')
    found = PRIORITY.fullmatch(message)
    if found:
        level = group(found, 'level').lower()
        return change(group(found, 'name'), [t for t in load_tasks() if not t.get('is_completed')], now,
                      lambda i: ('update_task', {'task_id': i, 'fields': {'priority': level}}), f'set {level} priority on')
    found = ADD.fullmatch(message)
    if found:
        return create(group(found, 'rest'), now, False)
    found = DONE.fullmatch(message)
    if found and not re.search(r'\band\b|^(?:what|when|how|if|who|why)\b', group(found, 'name'), re.I):
        return change(group(found, 'name'), [t for t in load_tasks() if not t.get('is_completed')], now,
                      lambda i: ('complete_task', {'task_id': i}), DONE_VERB)
    found = NEED.fullmatch(message)
    if found and not answering and not NEED_HELP.match(found['rest']):
        return create(found['rest'], now, False)

    today, tomorrow = TODAY.fullmatch(message), TOMORROW.fullmatch(message)
    if not (today or tomorrow or LIST.fullmatch(message) or FIRST.fullmatch(message)):
        return None
    tasks = [t for t in load_tasks() if not t.get('is_completed')]
    if not tasks:
        return 'You have no open tasks.', []
    later = now + dt.timedelta(days=36500)
    tasks.sort(key=lambda t: (when_due(t, now) or later, {'high': 0, 'low': 2}.get(t.get('priority'), 1)))
    if today or tomorrow:
        day = (now + dt.timedelta(days=1 if tomorrow else 0)).date()
        chosen = [t for t in tasks if (due := when_due(t, now)) and (due.date() == day or (today and due.date() < day))]
        name = 'tomorrow' if tomorrow else 'today'
        if chosen:
            return f'Set for {name}' + (' or overdue' if any(when_due(t, now).date() < day for t in chosen) else '') + f':\n{listing(chosen, now)}', []
        return f'Nothing is set for {name}. Your open tasks:\n{listing(tasks, now)}', []
    if FIRST.fullmatch(message):
        soon = [t for t in tasks if (due := when_due(t, now)) and due.date() <= now.date()]
        pick = (soon or sorted(tasks, key=lambda t: {'high': 0, 'low': 2}.get(t.get('priority'), 1)))[0]
        reason = ('it was due ' if when_due(pick, now) < now else "it's set for ") + spoken(when_due(pick, now), now) if soon else \
            "it's high priority" if pick.get('priority') == 'high' else 'nothing is due today or marked high priority, so it can go first'
        return f'Start with "{pick["title"]}": {reason}.', []
    return f"You have {len(tasks)} open task{'' if len(tasks) == 1 else 's'}:\n{listing(tasks, now)}", []
