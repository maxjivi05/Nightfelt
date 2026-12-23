package com.maxjivi05.nightfelt.push;

import android.Manifest;
import android.app.Activity;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import android.util.Log;

import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailabilityLight;
import com.google.firebase.FirebaseApp;
import com.google.firebase.messaging.FirebaseMessaging;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.lang.ref.WeakReference;
import java.util.Set;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;

public class InvitePush extends GodotPlugin {
	private static final int REQUEST = 7431;
	private static final Pattern ROOM = Pattern.compile("[A-Z0-9]{5}");
	private static final SignalInfo ANSWERED = new SignalInfo("answered", Boolean.class);
	private static final SignalInfo TOKEN = new SignalInfo("token", String.class);
	private static final SignalInfo OPENED = new SignalInfo("opened");
	private static volatile WeakReference<InvitePush> current = new WeakReference<>(null);

	private final AtomicReference<String> room = new AtomicReference<>("");

	public InvitePush(Godot godot) {
		super(godot);
		current = new WeakReference<>(this);
	}

	static void renewed(String token) {
		InvitePush push = current.get();
		if (push != null) {
			push.emitSignal(TOKEN, token);
		}
	}

	@Override
	public String getPluginName() {
		return "InvitePush";
	}

	@Override
	public Set<SignalInfo> getPluginSignals() {
		return Set.of(ANSWERED, TOKEN, OPENED);
	}

	@UsedByGodot
	public boolean available() {
		Context context = getContext();
		return context != null
				&& !FirebaseApp.getApps(context).isEmpty()
				&& GoogleApiAvailabilityLight.getInstance().isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS;
	}

	@UsedByGodot
	public boolean allowed() {
		NotificationManager manager = manager();
		return manager != null && manager.areNotificationsEnabled();
	}

	@UsedByGodot
	public void ask() {
		Activity activity = getActivity();
		if (activity == null) {
			return;
		}
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
				&& activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
			activity.runOnUiThread(() -> activity.requestPermissions(new String[] { Manifest.permission.POST_NOTIFICATIONS }, REQUEST));
		} else {
			emitSignal(ANSWERED, allowed());
		}
	}

	@Override
	public void onMainRequestPermissionsResult(int request, String[] permissions, int[] results) {
		if (request == REQUEST) {
			emitSignal(ANSWERED, allowed());
		}
	}

	@UsedByGodot
	public void settings() {
		Activity activity = getActivity();
		if (activity == null) {
			return;
		}
		Intent intent;
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
			intent = new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.getPackageName());
		} else {
			intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.getPackageName(), null));
		}
		activity.runOnUiThread(() -> {
			try {
				activity.startActivity(intent);
			} catch (ActivityNotFoundException missing) {
				Log.w("InvitePush", "No notification settings screen");
			}
		});
	}

	@UsedByGodot
	public void fetch() {
		if (!available()) {
			return;
		}
		FirebaseMessaging messaging = FirebaseMessaging.getInstance();
		messaging.setAutoInitEnabled(true);
		messaging.getToken().addOnCompleteListener(task -> {
			if (task.isSuccessful() && task.getResult() != null) {
				emitSignal(TOKEN, task.getResult());
			}
		});
	}

	@UsedByGodot
	public void stop() {
		if (!available()) {
			return;
		}
		FirebaseMessaging messaging = FirebaseMessaging.getInstance();
		messaging.setAutoInitEnabled(false);
		messaging.deleteToken();
	}

	@UsedByGodot
	public String take_room() {
		return room.getAndSet("");
	}

	@Override
	public void onMainResume() {
		channel();
		NotificationManager manager = manager();
		if (manager != null) {
			manager.cancelAll();
		}
		String wanted = read();
		if (!wanted.isEmpty()) {
			room.set(wanted);
			emitSignal(OPENED);
		}
	}

	private NotificationManager manager() {
		Context context = getContext();
		return context == null ? null : context.getSystemService(NotificationManager.class);
	}

	private void channel() {
		NotificationManager manager = manager();
		if (manager == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !available()) {
			return;
		}
		Context context = getContext();
		manager.createNotificationChannel(new NotificationChannel(context.getString(R.string.invite_channel), context.getString(R.string.invite_channel_name), NotificationManager.IMPORTANCE_HIGH));
	}

	private String read() {
		Activity activity = getActivity();
		Intent intent = activity == null ? null : activity.getIntent();
		if (intent == null || (intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
			return "";
		}
		try {
			String wanted = intent.getStringExtra("room");
			String message = intent.getStringExtra("google.message_id");
			intent.removeExtra("room");
			if (wanted == null || !ROOM.matcher(wanted).matches() || repeated(activity, message)) {
				return "";
			}
			return wanted;
		} catch (RuntimeException broken) {
			return "";
		}
	}

	private boolean repeated(Activity activity, String message) {
		if (message == null || message.length() > 200) {
			return false;
		}
		SharedPreferences seen = activity.getSharedPreferences("invite_push", Context.MODE_PRIVATE);
		if (message.equals(seen.getString("message", null))) {
			return true;
		}
		seen.edit().putString("message", message).apply();
		return false;
	}
}
