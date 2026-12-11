package mobile;

#if mobile
import flixel.FlxG;
import flixel.input.actions.FlxAction.FlxActionDigital;
import flixel.input.actions.FlxActionInput.FlxInputDevice;
import flixel.input.keyboard.FlxKey;
import funkin.backend.system.Controls.Control;
import funkin.game.PlayState;
import funkin.game.StrumLine;
import funkin.options.PlayerSettings;
import openfl.Lib;
import openfl.display.Shape;
import openfl.display.Sprite;
import openfl.display.Stage;
import openfl.events.Event;
import openfl.events.KeyboardEvent;
import openfl.events.TouchEvent;
import openfl.ui.Multitouch;
import openfl.ui.MultitouchInputMode;

using StringTools;

enum abstract TouchMode(Int) {
	var HIDDEN = 0;
	var MENU = 1;
	var GAMEPLAY = 2;
}

private class TouchPoint {
	public var x:Float;
	public var y:Float;
	public var lane:Int = -1;
	public var button:Int = -1;
	public var pause:Bool = false;

	public function new(x:Float, y:Float) {
		this.x = x;
		this.y = y;
	}
}

private typedef PadButton = {
	var control:Control;
	var preferred:Array<FlxKey>;
	var fallback:FlxKey;
	var x:Float;
	var y:Float;
	var r:Float;
	var icon:Int;
}

/**
 * Touch input for Codename Engine on phones. It sits above the game as an
 * OpenFL overlay, so it survives every state switch and works in scripted
 * (softcoded) states and mods too.
 *
 * - Gameplay: the screen is split into full-height lanes, one per strum of the
 *   player's strumline (4 for normal charts, any count for extra-key mods).
 *   Lanes feed the strumline directly through `mergeLanes`, so they work with
 *   any keybinds. A pause button sits in the top-right corner.
 * - Everywhere else: a D-pad and confirm/back buttons that press the player's
 *   own bound keys for UI_UP/DOWN/LEFT/RIGHT, ACCEPT and BACK.
 * - Android Back: BACK in menus, PAUSE in gameplay (instead of leaving the app).
 * - Editors are mouse-driven, so the overlay hides there. It also hides after a
 *   real keyboard is used, until the screen is touched again.
 */
class TouchControls extends Sprite {
	public static var instance(default, null):TouchControls;

	// Layout, as fractions of the shorter screen side. CI taps use the same maths.
	public static inline final BUTTON = 0.15;

	static inline final ICON_UP = 0;
	static inline final ICON_DOWN = 1;
	static inline final ICON_LEFT = 2;
	static inline final ICON_RIGHT = 3;
	static inline final ICON_ACCEPT = 4;
	static inline final ICON_BACK = 5;

	static final LANE_COLORS = [0xC24B99, 0x00FFFF, 0x12FA05, 0xF9393F];

	var gameStage:Stage;
	var shape = new Shape();
	var mode:TouchMode = HIDDEN;
	var touches:Map<Int, TouchPoint> = [];
	var buttons:Array<PadButton> = [];
	var hiddenByKeyboard = false;
	var synthesizing = false;
	var frame = 0;
	var down:Map<Int, Int> = [];
	var pulseUntil:Map<Int, Int> = [];
	var drawnSignature = "";
	var loggedTaps = 0;
	var loggedMerges = 0;

	// Gameplay lanes. Taps and releases are latched until the end of the next
	// game update, so a tap shorter than one frame still registers as a hit.
	var laneCount = 4;
	var laneTaps:Array<Bool> = [];
	var laneReleases:Array<Bool> = [];

	public function new() {
		super();
		instance = this;
		mouseEnabled = mouseChildren = false;
		addChild(shape);
		gameStage = Lib.current.stage;

		Multitouch.inputMode = MultitouchInputMode.TOUCH_POINT;
		gameStage.addEventListener(TouchEvent.TOUCH_BEGIN, onTouchBegin);
		gameStage.addEventListener(TouchEvent.TOUCH_MOVE, onTouchMove);
		gameStage.addEventListener(TouchEvent.TOUCH_END, onTouchEnd);
		gameStage.addEventListener(KeyboardEvent.KEY_DOWN, onRealKey);
		gameStage.addEventListener(Event.ENTER_FRAME, onEnterFrame);
		gameStage.addEventListener(Event.RESIZE, _ -> drawnSignature = "");

		final window = lime.app.Application.current.window;
		window.onKeyUp.add(onWindowKeyUp, false, 1000);
		window.onKeyDown.add(onWindowKeyDown, false, 1000);

		FlxG.signals.postUpdate.add(clearLaneLatches);
		FlxG.signals.postStateSwitch.add(() -> log('[cne-android] state ' + Type.getClassName(Type.getClass(FlxG.state))));
		log('[cne-android] touch controls ready');
	}

	static function log(message:String) {
		#if android
		AndroidLog.i(message);
		#else
		trace(message);
		#end
	}

	// ---------------------------------------------------------------- modes

	function currentMode():TouchMode {
		final state = FlxG.state;
		if (state == null) return HIDDEN;
		final name = Type.getClassName(Type.getClass(state));
		if (name != null && name.startsWith("funkin.editors.")) return HIDDEN;
		final game = PlayState.instance;
		if (game != null && state == game && state.subState == null && !game.paused && game.playerStrums != null)
			return GAMEPLAY;
		return MENU;
	}

	function onEnterFrame(_:Event) {
		frame++;
		final next = currentMode();
		if (next != mode) {
			releaseAll();
			touches.clear();
			for (i in 0...laneTaps.length) laneTaps[i] = laneReleases[i] = false;
			mode = next;
			log('[cne-android] touch mode ' + modeName(mode) + (mode == GAMEPLAY ? ' lanes=$laneCount' : ''));
		}
		for (key in [for (k => until in pulseUntil) if (frame >= until) k])
			keyUp(key);
		applyButtonKeys();
		redraw();
	}

	static function modeName(m:TouchMode)
		return switch (m) {
			case GAMEPLAY: "gameplay";
			case MENU: "menu";
			default: "hidden";
		};

	// ---------------------------------------------------------------- touches

	function onTouchBegin(e:TouchEvent) {
		hiddenByKeyboard = false;
		final t = new TouchPoint(e.stageX, e.stageY);
		touches.set(e.touchPointID, t);
		switch (mode) {
			case GAMEPLAY:
				if (inPauseButton(t.x, t.y)) {
					t.pause = true;
					pulse(keyFor(Control.PAUSE, [FlxKey.ENTER], FlxKey.ENTER));
					log('[cne-android] touch pause');
				} else {
					t.lane = laneAt(t.x);
					latchTap(t.lane);
				}
			case MENU:
				t.button = buttonAt(t.x, t.y);
				applyButtonKeys();
			default:
		}
	}

	function onTouchMove(e:TouchEvent) {
		final t = touches.get(e.touchPointID);
		if (t == null) return;
		t.x = e.stageX;
		t.y = e.stageY;
		switch (mode) {
			case GAMEPLAY if (!t.pause):
				final lane = laneAt(t.x);
				if (lane != t.lane) { // sliding into a neighbouring lane presses it
					latchRelease(t.lane);
					t.lane = lane;
					latchTap(lane);
				}
			case MENU:
				t.button = buttonAt(t.x, t.y);
				applyButtonKeys();
			default:
		}
	}

	function onTouchEnd(e:TouchEvent) {
		final t = touches.get(e.touchPointID);
		if (t == null) return;
		touches.remove(e.touchPointID);
		if (mode == GAMEPLAY && t.lane >= 0) latchRelease(t.lane);
		if (mode == MENU) applyButtonKeys();
	}

	// ---------------------------------------------------------------- gameplay lanes

	inline function laneAt(x:Float):Int {
		final w = gameStage.stageWidth;
		final lane = Std.int(x / w * laneCount);
		return lane < 0 ? 0 : (lane >= laneCount ? laneCount - 1 : lane);
	}

	function ensureLanes(count:Int) {
		while (laneTaps.length < count) {
			laneTaps.push(false);
			laneReleases.push(false);
		}
	}

	function latchTap(lane:Int) {
		ensureLanes(lane + 1);
		laneTaps[lane] = true;
		if (loggedTaps < 40) {
			loggedTaps++;
			log('[cne-android] lane tap $lane/$laneCount');
		}
	}

	function latchRelease(lane:Int) {
		if (lane < 0) return;
		ensureLanes(lane + 1);
		laneReleases[lane] = true;
	}

	function laneHeld(lane:Int):Bool {
		for (t in touches) if (!t.pause && t.lane == lane) return true;
		return false;
	}

	function clearLaneLatches() {
		for (i in 0...laneTaps.length) laneTaps[i] = laneReleases[i] = false;
	}

	/**
	 * Called by every player StrumLine right after it reads its controls and
	 * before scripts see the input (`onInputUpdate`), so touch works for any
	 * keybinds and any strum count.
	 */
	public static function mergeLanes(strumLine:StrumLine, pressed:Array<Bool>, justPressed:Array<Bool>, justReleased:Array<Bool>) {
		final self = instance;
		if (self == null || self.mode != GAMEPLAY) return;
		final count = strumLine.members.length;
		if (count <= 0) return;
		if (count != self.laneCount) {
			self.laneCount = count;
			for (t in self.touches) if (!t.pause) t.lane = self.laneAt(t.x);
			log('[cne-android] lanes=$count');
		}
		self.ensureLanes(count);
		for (i in 0...count) {
			final held = self.laneHeld(i);
			final tapped = self.laneTaps[i];
			if (held || tapped) pressed[i] = true;
			if (tapped) {
				justPressed[i] = true;
				if (self.loggedMerges < 40) {
					self.loggedMerges++;
					log('[cne-android] strumline input from touch lane $i/$count');
				}
			}
			if (self.laneReleases[i] && !held) justReleased[i] = true;
		}
	}

	function inPauseButton(x:Float, y:Float):Bool {
		final b = buttonSize();
		return x >= gameStage.stageWidth - b * 1.1 && y <= b * 1.1;
	}

	// ---------------------------------------------------------------- menu pad

	inline function buttonSize():Float
		return Math.min(gameStage.stageWidth, gameStage.stageHeight) * BUTTON;

	function layoutButtons() {
		final w = gameStage.stageWidth, h = gameStage.stageHeight, b = buttonSize();
		final cx = b * 1.6, cy = h - b * 1.6, r = b * 0.48;
		buttons = [
			{control: Control.UP, preferred: [FlxKey.UP], fallback: FlxKey.UP, x: cx, y: cy - b, r: r, icon: ICON_UP},
			{control: Control.DOWN, preferred: [FlxKey.DOWN], fallback: FlxKey.DOWN, x: cx, y: cy + b, r: r, icon: ICON_DOWN},
			{control: Control.LEFT, preferred: [FlxKey.LEFT], fallback: FlxKey.LEFT, x: cx - b, y: cy, r: r, icon: ICON_LEFT},
			{control: Control.RIGHT, preferred: [FlxKey.RIGHT], fallback: FlxKey.RIGHT, x: cx + b, y: cy, r: r, icon: ICON_RIGHT},
			{control: Control.ACCEPT, preferred: [FlxKey.ENTER, FlxKey.SPACE], fallback: FlxKey.ENTER, x: w - b * 1.2, y: h - b * 1.2, r: r * 1.1, icon: ICON_ACCEPT},
			{control: Control.BACK, preferred: [FlxKey.ESCAPE, FlxKey.BACKSPACE], fallback: FlxKey.ESCAPE, x: w - b * 2.5, y: h - b * 0.9, r: r, icon: ICON_BACK},
		];
	}

	function buttonAt(x:Float, y:Float):Int {
		if (buttons.length == 0) layoutButtons();
		for (i => btn in buttons) {
			final dx = x - btn.x, dy = y - btn.y, hit = btn.r * 1.25;
			if (dx * dx + dy * dy <= hit * hit) return i;
		}
		return -1;
	}

	function applyButtonKeys() {
		final wanted:Array<Int> = [];
		if (mode == MENU) for (t in touches) if (t.button >= 0 && t.button < buttons.length) {
			final btn = buttons[t.button];
			final key = keyFor(btn.control, btn.preferred, btn.fallback);
			if (!wanted.contains(key)) wanted.push(key);
		}
		for (key in wanted) if (!down.exists(key)) keyDown(key);
		// Keep a key down for at least one frame so a very quick tap still counts.
		for (key in [for (k => since in down) if (!wanted.contains(k) && !pulseUntil.exists(k) && since < frame) k])
			keyUp(key);
	}

	/** The player's bound key for a control, preferring the given keys. */
	static function keyFor(control:Control, preferred:Array<FlxKey>, fallback:FlxKey):Int {
		final bound:Array<Int> = [];
		try {
			final action:FlxActionDigital = cast PlayerSettings.solo.controls.getActionFromControl(control);
			for (input in action.inputs) if (input.device == FlxInputDevice.KEYBOARD) bound.push(input.inputID);
		} catch (_:Dynamic) {}
		for (key in preferred) if (bound.contains(key)) return key;
		return bound.length > 0 ? bound[0] : fallback;
	}

	// ---------------------------------------------------------------- keys

	function keyDown(key:Int) {
		down.set(key, frame);
		dispatchKey(KeyboardEvent.KEY_DOWN, key);
	}

	function keyUp(key:Int) {
		down.remove(key);
		pulseUntil.remove(key);
		dispatchKey(KeyboardEvent.KEY_UP, key);
	}

	/** Presses a key and releases it two frames later. */
	function pulse(key:Int) {
		if (!down.exists(key)) keyDown(key);
		pulseUntil.set(key, frame + 2);
	}

	function releaseAll() {
		for (key in [for (k in down.keys()) k]) keyUp(key);
	}

	function dispatchKey(type:String, key:Int) {
		synthesizing = true;
		try {
			gameStage.dispatchEvent(new KeyboardEvent(type, true, false, 0, key));
		} catch (e:Dynamic) {
			log('[cne-android] key dispatch failed: $e');
		}
		synthesizing = false;
	}

	function onRealKey(e:KeyboardEvent) {
		if (synthesizing) return;
		final k = e.keyCode;
		// Hide the pad for a real keyboard; ignore system keys such as Back.
		if ((k >= 65 && k <= 90) || (k >= 37 && k <= 40) || k == 13 || k == 32) hiddenByKeyboard = true;
	}

	function onWindowKeyDown(key:lime.ui.KeyCode, _:lime.ui.KeyModifier) {
		if (key == lime.ui.KeyCode.APP_CONTROL_BACK) lime.app.Application.current.window.onKeyDown.cancel();
	}

	function onWindowKeyUp(key:lime.ui.KeyCode, _:lime.ui.KeyModifier) {
		if (key != lime.ui.KeyCode.APP_CONTROL_BACK) return;
		// Cancelling stops lime from sending the app to the background.
		lime.app.Application.current.window.onKeyUp.cancel();
		if (mode == GAMEPLAY) pulse(keyFor(Control.PAUSE, [FlxKey.ENTER], FlxKey.ENTER));
		else pulse(keyFor(Control.BACK, [FlxKey.ESCAPE, FlxKey.BACKSPACE], FlxKey.ESCAPE));
		log('[cne-android] system back in ' + modeName(mode));
	}

	// ---------------------------------------------------------------- drawing

	function redraw() {
		final visible = mode != HIDDEN && !hiddenByKeyboard;
		var signature = '${modeName(mode)}|$visible|${gameStage.stageWidth}x${gameStage.stageHeight}';
		if (visible && mode == GAMEPLAY) {
			signature += '|$laneCount';
			for (i in 0...laneCount) signature += laneHeld(i) ? "1" : "0";
		} else if (visible && mode == MENU) {
			for (key in down.keys()) signature += ',$key';
		}
		if (signature == drawnSignature) return;
		drawnSignature = signature;

		final g = shape.graphics;
		g.clear();
		layoutButtons();
		if (!visible) return;

		final w = gameStage.stageWidth, h = gameStage.stageHeight;
		if (mode == GAMEPLAY) {
			// Lanes stay invisible except a soft flash while held.
			final laneW = w / laneCount;
			for (i in 0...laneCount) if (laneHeld(i)) {
				final color = laneCount == 4 ? LANE_COLORS[i] : 0xFFFFFF;
				g.beginFill(color, 0.16);
				g.drawRect(i * laneW, 0, laneW, h);
				g.endFill();
			}
			final b = buttonSize(), px = w - b * 0.6, py = b * 0.5, s = b * 0.22;
			g.beginFill(0x000000, 0.25);
			g.drawCircle(px, py, b * 0.38);
			g.endFill();
			g.beginFill(0xFFFFFF, 0.6);
			g.drawRect(px - s * 0.9, py - s, s * 0.6, s * 2);
			g.drawRect(px + s * 0.3, py - s, s * 0.6, s * 2);
			g.endFill();
			return;
		}

		for (btn in buttons) {
			final pressed = down.exists(keyFor(btn.control, btn.preferred, btn.fallback));
			g.lineStyle(3, 0xFFFFFF, pressed ? 0.9 : 0.5);
			g.beginFill(pressed ? 0xFFFFFF : 0x000000, pressed ? 0.35 : 0.3);
			g.drawCircle(btn.x, btn.y, btn.r);
			g.endFill();
			g.lineStyle();
			drawIcon(g, btn.icon, btn.x, btn.y, btn.r * 0.5);
		}
	}

	static function drawIcon(g:openfl.display.Graphics, icon:Int, x:Float, y:Float, s:Float) {
		switch (icon) {
			case ICON_ACCEPT:
				g.lineStyle(s * 0.35, 0x7CFF7C, 0.9);
				g.moveTo(x - s * 0.8, y);
				g.lineTo(x - s * 0.2, y + s * 0.6);
				g.lineTo(x + s * 0.8, y - s * 0.6);
				g.lineStyle();
			case ICON_BACK:
				g.lineStyle(s * 0.35, 0xFF7C7C, 0.9);
				g.moveTo(x - s * 0.6, y - s * 0.6);
				g.lineTo(x + s * 0.6, y + s * 0.6);
				g.moveTo(x + s * 0.6, y - s * 0.6);
				g.lineTo(x - s * 0.6, y + s * 0.6);
				g.lineStyle();
			default:
				final pts = switch (icon) {
					case ICON_UP: [0.0, -1.0, -0.85, 0.6, 0.85, 0.6];
					case ICON_DOWN: [0.0, 1.0, -0.85, -0.6, 0.85, -0.6];
					case ICON_LEFT: [-1.0, 0.0, 0.6, -0.85, 0.6, 0.85];
					default: [1.0, 0.0, -0.6, -0.85, -0.6, 0.85];
				};
				g.beginFill(0xFFFFFF, 0.85);
				g.moveTo(x + pts[0] * s, y + pts[1] * s);
				g.lineTo(x + pts[2] * s, y + pts[3] * s);
				g.lineTo(x + pts[4] * s, y + pts[5] * s);
				g.lineTo(x + pts[0] * s, y + pts[1] * s);
				g.endFill();
		}
	}
}
#end
