from collections import Counter, OrderedDict, deque
from collections.abc import Callable
from datetime import UTC, datetime, timedelta
from math import ceil
from threading import Lock


class SmsRateLimitError(Exception):
    def __init__(self, retry_after: int) -> None:
        self.retry_after = retry_after
        super().__init__(retry_after)


class _Window:
    """One key space ordered by last event. Callers hold the limiter lock."""

    def __init__(self, limit: int, duration: timedelta, cooldown: int = 0) -> None:
        self.limit = limit
        self.duration = duration
        self.cooldown = timedelta(seconds=cooldown)
        self.events: OrderedDict[str, deque[datetime]] = OrderedDict()
        self.pending: Counter[str] = Counter()

    def retry(self, key: str, now: datetime) -> int:
        cutoff = now - max(self.duration, self.cooldown)
        while self.events and next(iter(self.events.values()))[-1] <= cutoff:
            self.events.popitem(last=False)
        recent = self.events.get(key)
        pending = self.pending[key]
        wait = 1 if self.cooldown and pending else 0
        if recent:
            wait = max(wait, ceil((recent[-1] + self.cooldown - now).total_seconds()))
            if wait and self.cooldown >= self.duration:
                return wait
            while recent and recent[0] <= now - self.duration:
                recent.popleft()
            if not recent:
                del self.events[key]
        if self.limit > 0 and pending + (len(recent) if recent else 0) >= self.limit:
            wait = max(
                wait, ceil((recent[0] + self.duration - now).total_seconds()) if recent else 1
            )
        return wait

    def finish(self, key: str, now: datetime, record: bool) -> None:
        self.pending[key] -= 1
        if not self.pending[key]:
            del self.pending[key]
        if record and (self.limit > 0 or self.cooldown):
            self.events.setdefault(key, deque(maxlen=max(1, self.limit))).append(now)
            self.events.move_to_end(key)


class SmsRateLimiter:
    def __init__(
        self,
        *,
        send_cooldown_seconds: int,
        phone_send_limit_per_hour: int,
        ip_send_limit_per_hour: int,
        phone_verify_failure_limit: int,
        ip_verify_failure_limit: int,
        verify_failure_window_seconds: int,
        now: Callable[[], datetime] | None = None,
    ) -> None:
        hour = timedelta(hours=1)
        window = timedelta(seconds=verify_failure_window_seconds)
        self._send = (
            _Window(phone_send_limit_per_hour, hour, send_cooldown_seconds),
            _Window(ip_send_limit_per_hour, hour),
        )
        self._verify = (
            _Window(phone_verify_failure_limit, window),
            _Window(ip_verify_failure_limit, window),
        )
        self._now = now or (lambda: datetime.now(UTC))
        self._lock = Lock()

    def attempt[T](self, phone: str, ip: str, operation: Callable[[], T], *, verify: bool) -> T:
        """Reserve capacity atomically, without holding the lock during network I/O."""
        by_phone, by_ip = self._verify if verify else self._send
        with self._lock:
            now = self._now()
            retry = max(by_phone.retry(phone, now), by_ip.retry(ip, now))
            if retry:
                raise SmsRateLimitError(retry)
            by_phone.pending[phone] += 1
            by_ip.pending[ip] += 1

        record = verified = False
        try:
            result = operation()
            verified = verify and bool(result)
            record = not verified
            return result
        finally:
            with self._lock:
                now = self._now()
                by_phone.finish(phone, now, record)
                by_ip.finish(ip, now, record)
                # A successful verification only resets this phone's failures.
                if verified:
                    by_phone.events.pop(phone, None)

    def retry_after_send(self, phone: str, ip_address: str) -> int:
        """Report the current send delay without reserving a slot."""
        with self._lock:
            now = self._now()
            return max(self._send[0].retry(phone, now), self._send[1].retry(ip_address, now))

    def reset(self) -> None:
        """Clear recorded events without losing in-flight reservations."""
        with self._lock:
            for window in (*self._send, *self._verify):
                window.events.clear()
