This is the contents of lib/StatsService.vala:

```vala
namespace Demo.Stats;

public class Thresholds : Object {
	public int warning_sessions { get; set; default = 100; }
	public int warning_errors { get; set; default = 10; }
}

public class Service : Object {
	public signal void updated ();
	public signal void threshold_exceeded (string metric);

	private int _sessions;
	private int _errors;
	private Thresholds _thresholds;

	public int sessions {
		get { return _sessions; }
	}

	public int errors {
		get { return _errors; }
	}

	public Thresholds thresholds {
		get { return _thresholds; }
	}

	public Service () {
		_sessions = 0;
		_errors = 0;
		_thresholds = new Thresholds ();
	}

	public void record_session () {
		_sessions++;
		notify_property ("sessions");
		check_threshold ("sessions", _sessions, _thresholds.warning_sessions);
		updated ();
	}

	public void record_error () {
		_errors++;
		notify_property ("errors");
		check_threshold ("errors", _errors, _thresholds.warning_errors);
		updated ();
	}

	private void check_threshold (string metric, int value, int limit) {
		if (value >= limit) {
			threshold_exceeded (metric);
		}
	}

	public void reset () {
		_sessions = 0;
		_errors = 0;
		notify_property ("sessions");
		notify_property ("errors");
		updated ();
	}

	public int bump () {
		record_session ();
		return _sessions;
	}

	public void dump (StringBuilder sb) {
		sb.append_printf ("sessions=%d errors=%d\n", _sessions, _errors);
	}

	public bool healthy () {
		return _errors < _thresholds.warning_errors;
	}

	public double error_rate () {
		if (_sessions == 0) {
			return 0.0;
		}
		return (double) _errors / (double) _sessions;
	}

	public void merge (Service other) {
		_sessions += other._sessions;
		_errors += other._errors;
		notify_property ("sessions");
		notify_property ("errors");
		updated ();
	}
}
```

Please make two changes in one edit: set the default for warning_sessions to 120, and make healthy() return false when there are no sessions yet (keep the existing error check).