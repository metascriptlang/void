package dev.metascript.voidapp;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.text.InputType;
import android.view.Choreographer;
import android.view.Display;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;
import android.widget.FrameLayout;

import java.util.concurrent.CompletableFuture;

// The root view of a voidRun app on Android: the surface bridgeAndroidApp.c renders into, and the
// touches, keys, IME text and insets it turns into app events. The view's own fields belong to the UI
// thread. The program outlives the activity: a later activity's view shows the one already running. It, its frames and every native call but nativeHandlesKey run on `app`'s thread. The
// UI thread never waits for it, as GLSurfaceView's GLThread in Godot e7cfa29.
public final class VoidAppView extends SurfaceView implements SurfaceHolder.Callback, Choreographer.FrameCallback {
	static final long APP_STACK_BYTES = 8L << 20;
	static final int TOUCH_BEGAN = 0, TOUCH_MOVED = 1, TOUCH_ENDED = 2, TOUCH_CANCELLED = 3;

	private static Handler app;
	private static VoidAppView shown;

	private volatile boolean hasSurface;
	private boolean textInput;
	private String composing = "";

	private boolean appRunning = true;
	private boolean framePosted;
	private volatile boolean frameShown;

	static native boolean nativeHandlesKey(boolean down, int keyCode, int metaState, int unicode);
	native void nativeStart();
	native void nativeRunning(boolean on);
	native void nativeIntent(Intent intent);
	native void nativeRun(long fn, long arg);
	native boolean nativeSurface(Object surface, int width, int height);
	native void nativeSurfaceGone();
	native boolean nativeFrame();
	native void nativeTouch(int phase, long[] ids, float[] xs, float[] ys, int changed);
	native void nativeKey(boolean down, int keyCode, int metaState, int repeat, int unicode);
	native void nativeCommit(String text);
	native void nativePreedit(String text, int cursor);
	native void nativeInsets(int top, int left, int bottom, int right, int keyboard);
	native void nativeFocus(boolean focused);

	public VoidAppView(Context context) {
		super(context);
		if (app == null) app = startAppThread();
		getHolder().addCallback(this);
		setFocusable(true);
		setFocusableInTouchMode(true);
		setOnApplyWindowInsetsListener((view, insets) -> {
			reportInsets(insets);
			return insets;
		});
	}

	private static Handler startAppThread() {
		CompletableFuture<Handler> started = new CompletableFuture<>();
		new Thread(null, () -> {
			Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY);
			Looper.prepare();
			started.complete(new Handler(Looper.myLooper()));
			Looper.loop();
		}, "VoidApp", APP_STACK_BYTES).start();
		return started.join();
	}

	public void start() { app.post(this::nativeStart); }

	public void postToApp(long fn, long arg) { app.post(() -> nativeRun(fn, arg)); }

	public void newIntent(Intent intent) { app.post(() -> nativeIntent(intent)); }

	public void finishActivity() {
		post(() -> ((Activity) getContext()).finish());
	}

	public void attach(FrameLayout root) {
		Context context = getContext();
		if (context instanceof Activity) {
			Activity activity = (Activity) context;
			activity.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
			if (Build.VERSION.SDK_INT >= 30) activity.getWindow().setDecorFitsSystemWindows(false);
		}
		root.addView(this, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
		requestFocus();
		drawOnceFrameShown(root);
	}

	// The system keeps its splash until the window first draws, which waits here for the first frame that
	// nothing holds back, as Flutter's delayFirstAndroidViewDraw (FlutterActivityAndFragmentDelegate.java:568
	// @f1019913). A SurfaceView gets its surface without that draw; a TextureView would wait for it for ever.
	private void drawOnceFrameShown(View root) {
		root.getViewTreeObserver().addOnPreDrawListener(new ViewTreeObserver.OnPreDrawListener() {
			@Override
			public boolean onPreDraw() {
				if (frameShown) root.getViewTreeObserver().removeOnPreDrawListener(this);
				return frameShown;
			}
		});
	}

	public void setRunning(boolean on) {
		app.post(() -> {
			appRunning = on;
			nativeRunning(on);
			postFrame();
		});
	}

	public void setTextInput(boolean on) { post(() -> showTextInput(on)); }

	public void setStatusBar(boolean hidden, boolean darkIcons) {
		post(() -> {
			if (getContext() instanceof Activity) showStatusBar(((Activity) getContext()).getWindow(), !hidden, darkIcons);
		});
	}

	private static void showStatusBar(Window window, boolean shown, boolean darkIcons) {
		if (Build.VERSION.SDK_INT >= 30) {
			final WindowInsetsController bars = window.getInsetsController();
			final int light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS;
			bars.setSystemBarsAppearance(darkIcons ? light : 0, light);
			if (shown) bars.show(WindowInsets.Type.statusBars());
			else bars.hide(WindowInsets.Type.statusBars());
			return;
		}
		final View decor = window.getDecorView();
		final int light = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
		final int flags = decor.getSystemUiVisibility();
		decor.setSystemUiVisibility(darkIcons ? flags | light : flags & ~light);
		if (shown) window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
		else window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
	}

	private void showTextInput(boolean on) {
		if (textInput == on) return;
		textInput = on;
		InputMethodManager imm = (InputMethodManager) getContext().getSystemService(Context.INPUT_METHOD_SERVICE);
		if (!on) finishComposing();
		imm.restartInput(this);
		if (on) {
			requestFocus();
			imm.showSoftInput(this, 0);
		} else {
			imm.hideSoftInputFromWindow(getWindowToken(), 0);
		}
	}

	private void reportInsets(WindowInsets insets) {
		final int top, left, bottom, right, keyboard;
		if (Build.VERSION.SDK_INT >= 30) {
			android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
			top = bars.top;
			left = bars.left;
			bottom = bars.bottom;
			right = bars.right;
			keyboard = insets.getInsets(WindowInsets.Type.ime()).bottom;
		} else {
			top = insets.getSystemWindowInsetTop();
			left = insets.getSystemWindowInsetLeft();
			bottom = insets.getSystemWindowInsetBottom();
			right = insets.getSystemWindowInsetRight();
			keyboard = 0;
		}
		app.post(() -> nativeInsets(top, left, bottom, right, keyboard));
	}

	private boolean drawable() { return appRunning && shown == this && hasSurface; }

	private void postFrame() {
		if (!drawable() || framePosted) return;
		framePosted = true;
		Choreographer.getInstance().postFrameCallback(this);
	}

	@Override
	public void doFrame(long frameTimeNanos) {
		framePosted = false;
		if (!drawable()) return;
		if (nativeFrame()) frameShown = true;
		postFrame();
	}

	@Override
	public void surfaceCreated(SurfaceHolder holder) {}

	private static final float UNREAD_RATE = 60;

	private static Display.Mode fastestMode(Display display) {
		final Display.Mode now = display.getMode();
		Display.Mode fastest = now;
		for (Display.Mode mode : display.getSupportedModes()) {
			if (mode.getPhysicalWidth() != now.getPhysicalWidth() || mode.getPhysicalHeight() != now.getPhysicalHeight()) continue;
			if (mode.getRefreshRate() > fastest.getRefreshRate()) fastest = mode;
		}
		return fastest;
	}

	// Android 15 holds a game that asks for no rate at 60 Hz; the system still lowers this for heat and power.
	private void askForFastestRate(Surface surface) {
		final Display display = getDisplay();
		final Display.Mode fastest = display == null ? null : fastestMode(display);
		final float rate = fastest == null ? UNREAD_RATE : fastest.getRefreshRate();
		if (Build.VERSION.SDK_INT >= 31) {
			surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT, Surface.CHANGE_FRAME_RATE_ALWAYS);
		} else if (Build.VERSION.SDK_INT >= 30) {
			surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT);
		} else if (fastest != null && getContext() instanceof Activity) {
			final Window window = ((Activity) getContext()).getWindow();
			final WindowManager.LayoutParams attributes = window.getAttributes();
			if (attributes.preferredDisplayModeId == fastest.getModeId()) return;
			attributes.preferredDisplayModeId = fastest.getModeId();
			window.setAttributes(attributes);
		}
	}

	@Override
	public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
		final Surface surface = holder.getSurface();
		askForFastestRate(surface);
		hasSurface = true;
		app.post(() -> {
			if (!hasSurface) return;
			if (shown != this) nativeSurfaceGone();
			shown = nativeSurface(surface, width, height) ? this : null;
			postFrame();
		});
	}

	@Override
	public void surfaceDestroyed(SurfaceHolder holder) {
		hasSurface = false;
		app.post(() -> {
			if (shown != this) return;
			shown = null;
			nativeSurfaceGone();
		});
	}

	@Override
	public void onWindowFocusChanged(boolean focused) {
		super.onWindowFocusChanged(focused);
		app.post(() -> nativeFocus(focused));
	}

	@Override
	public boolean onTouchEvent(MotionEvent e) {
		final int phase;
		final int changed;
		switch (e.getActionMasked()) {
			case MotionEvent.ACTION_DOWN:
			case MotionEvent.ACTION_POINTER_DOWN:
				phase = TOUCH_BEGAN;
				changed = e.getActionIndex();
				break;
			case MotionEvent.ACTION_MOVE:
				phase = TOUCH_MOVED;
				changed = -1;
				break;
			case MotionEvent.ACTION_UP:
			case MotionEvent.ACTION_POINTER_UP:
				phase = TOUCH_ENDED;
				changed = e.getActionIndex();
				break;
			case MotionEvent.ACTION_CANCEL:
				phase = TOUCH_CANCELLED;
				changed = -1;
				break;
			default:
				return false;
		}
		final int n = e.getPointerCount();
		long[] ids = new long[n];
		float[] xs = new float[n];
		float[] ys = new float[n];
		for (int i = 0; i < n; i++) {
			ids[i] = e.getPointerId(i);
			xs[i] = e.getX(i);
			ys[i] = e.getY(i);
		}
		app.post(() -> nativeTouch(phase, ids, xs, ys, changed));
		return true;
	}

	private boolean key(KeyEvent e) {
		final int action = e.getAction();
		if (action == KeyEvent.ACTION_MULTIPLE && e.getKeyCode() == KeyEvent.KEYCODE_UNKNOWN) {
			commit(e.getCharacters());
			return true;
		}
		if (action != KeyEvent.ACTION_DOWN && action != KeyEvent.ACTION_UP) return false;
		final int meta = e.getMetaState();
		final int unicode = e.getUnicodeChar(meta & ~(KeyEvent.META_CTRL_MASK | KeyEvent.META_META_MASK));
		final boolean down = action == KeyEvent.ACTION_DOWN;
		final int code = e.getKeyCode();
		final int repeat = e.getRepeatCount();
		app.post(() -> nativeKey(down, code, meta, repeat, unicode));
		return nativeHandlesKey(down, code, meta, unicode);
	}

	private void commit(String text) { app.post(() -> nativeCommit(text)); }

	private void preedit(String text) { app.post(() -> nativePreedit(text, text.length())); }

	@Override
	public boolean onKeyDown(int keyCode, KeyEvent e) { return key(e) || super.onKeyDown(keyCode, e); }

	@Override
	public boolean onKeyUp(int keyCode, KeyEvent e) { return key(e) || super.onKeyUp(keyCode, e); }

	@Override
	public boolean onKeyMultiple(int keyCode, int count, KeyEvent e) { return key(e) || super.onKeyMultiple(keyCode, count, e); }

	@Override
	public boolean onCheckIsTextEditor() { return textInput; }

	private void finishComposing() {
		if (composing.isEmpty()) return;
		final String text = composing;
		composing = "";
		preedit("");
		commit(text);
	}

	@Override
	public InputConnection onCreateInputConnection(EditorInfo info) {
		if (!textInput) return null;
		info.inputType = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE;
		info.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_FLAG_NO_EXTRACT_UI | EditorInfo.IME_ACTION_NONE;
		return new BaseInputConnection(this, false) {
			@Override
			public boolean commitText(CharSequence text, int newCursorPosition) {
				if (!composing.isEmpty()) {
					composing = "";
					preedit("");
				}
				commit(text.toString());
				return true;
			}

			@Override
			public boolean setComposingText(CharSequence text, int newCursorPosition) {
				composing = text.toString();
				preedit(composing);
				return true;
			}

			@Override
			public boolean finishComposingText() {
				finishComposing();
				return true;
			}

			@Override
			public boolean deleteSurroundingText(int beforeLength, int afterLength) {
				for (int i = 0; i < beforeLength; i++) {
					key(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DEL));
					key(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DEL));
				}
				return true;
			}

			@Override
			public boolean sendKeyEvent(KeyEvent e) { return key(e); }
		};
	}
}
