// Adapted from Joyride's SkydiveEditor (https://github.com/fundotinc/joyride), MIT License,
// Copyright (c) 2026 Thomas Dimson and contributors. See assets/licenses/joyride.txt.
// Changes for Chat Fusion: no accessibility input-method binding (Chat Fusion's service does not
// declare one), so only the node path is kept: replace the selection with ACTION_SET_TEXT, select
// all, and Enter/Next through the IME action. Password and PIN fields are always refused.
package io.chatfusion.flutter.live

import android.accessibilityservice.AccessibilityService
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

/** Commit one edit to the focused editor. Never uses the clipboard or retries an uncertain edit. */
internal object LiveEditor {
    fun sensitive(type: Int) = when (type and (InputType.TYPE_MASK_CLASS or InputType.TYPE_MASK_VARIATION)) {
        0x81, 0x91, 0xe1, 0x12 -> true // password, visible password, web password, numeric password
        else -> false
    }

    /** The focused, editable, non-secret field, or why there is none. */
    fun focused(ax: AccessibilityService): Pair<AccessibilityNodeInfo?, String?> {
        val node = ax.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return null to "No text field is focused. Tap one first."
        if (!node.refresh() || !node.isEnabled || !node.isEditable) return null to "The focused element is not an editable field."
        if (node.isPassword || sensitive(node.inputType)) return null to "That is a password or PIN field. Live Assist never types there; ask the person to type it."
        return node to null
    }

    /** Types [text] in place of the current selection (at the cursor when nothing is selected). */
    fun type(ax: AccessibilityService, text: String, replaceAll: Boolean): JSONObject {
        if (text.isEmpty() || text.length > 8192) return fail("Text must be 1 to 8192 characters.")
        val (node, why) = focused(ax)
        if (node == null) return fail(why!!)
        val existing = if (Build.VERSION.SDK_INT >= 26 && node.isShowingHintText) "" else node.text?.toString().orEmpty()
        var start = minOf(node.textSelectionStart, node.textSelectionEnd)
        var end = maxOf(node.textSelectionStart, node.textSelectionEnd)
        if (replaceAll) { start = 0; end = existing.length }
        if (start < 0 || end > existing.length) { start = existing.length; end = existing.length }
        // Never replace unknown or truncated content.
        if (node.text == null && end != 0) return fail("Can't read the field's text, so it was left alone.")
        val result = existing.replaceRange(start, end, text)
        val ok = node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, result)
        })
        if (ok && end < existing.length) node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, start + text.length)
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, start + text.length)
        })
        return if (ok) JSONObject().put("ok", true).put("typed", text.length) else fail("The field refused the text.")
    }

    /** enter (the field's own action: search, next, go…), select_all, backspace. */
    fun key(ax: AccessibilityService, key: String): JSONObject {
        val (node, why) = focused(ax)
        if (node == null) return fail(why!!)
        val existing = node.text?.toString().orEmpty()
        return when (key.lowercase()) {
            "select_all", "ctrl+a" -> {
                if (existing.isEmpty()) return fail("The field is empty.")
                done(node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, 0)
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, existing.length)
                }))
            }
            "backspace" -> {
                val s = minOf(node.textSelectionStart, node.textSelectionEnd)
                val e = maxOf(node.textSelectionStart, node.textSelectionEnd)
                val (a, b) = if (s in 0..existing.length && e in 0..existing.length && s != e) s to e
                    else if (existing.isNotEmpty()) (if (e in 1..existing.length) e - 1 to e else existing.length - 1 to existing.length)
                    else return fail("The field is empty.")
                done(node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
                    putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, existing.removeRange(a, b))
                }))
            }
            "enter", "return" -> if (Build.VERSION.SDK_INT >= 30)
                done(node.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id))
                else fail("Enter needs Android 11 or newer.")
            else -> fail("key must be enter, select_all or backspace")
        }
    }

    private fun done(ok: Boolean) = if (ok) JSONObject().put("ok", true) else fail("The field refused it.")
    private fun fail(why: String) = JSONObject().put("ok", false).put("error", why)
}
