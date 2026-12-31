/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * One thing said to Orby: recorded from the microphone until the speaker stops (or lets go of the talk key), and turned
 * into words by the desktop's dictation server, on this computer.
 */
class Orby.Hearing : Object {
    private Marble.Myna myna;
    private Microphone microphone = new Microphone ();
    private Marble.Speech.Endpoint endpoint;
    private Marble.Myna.Recognition? recognition = null;
    private float[] recording;
    private int recorded = 0;
    private bool held = false;
    private bool heard_nothing = false;
    private SourceFunc? resume = null;
    private Cancellable cancel = new Cancellable ();
    private int64 began = 0;
    // A key let go at once was a tap: the words come after it
    private const int64 TAP = 400 * TimeSpan.MILLISECOND;

    /** How loud what is coming in is, from 0 to 1 */
    public signal void level (double value);

    public Hearing (Marble.Myna myna) {
        this.myna = myna;
        microphone.heard.connect (take);
        microphone.failed.connect (() => finish ());
    }

    /*
     * The words said, "" when nothing was. With held, the recording goes on until release () is called; otherwise it
     * ends when the speaker stops.
     */
    public async string listen (bool held) throws Error {
        this.held = held;
        endpoint = new Marble.Speech.Endpoint ();
        recording = new float[Marble.Speech.RATE * Marble.Speech.LONGEST];
        recorded = 0;
        began = get_monotonic_time ();
        if (!microphone.start ()) throw new IOError.FAILED (_("The microphone could not be used"));
        // The speech server loads its model as it starts, so it starts while the speaker is still talking
        recognition = myna.begin (Marble.Speech.language (Intl.get_language_names ()[0]));
        // A microphone that gives nothing at all must not keep Orby waiting
        var patience = Timeout.add_seconds (Marble.Speech.LONGEST + 2, () => {
            finish ();
            return Source.CONTINUE;
        });
        resume = listen.callback;
        yield;
        Source.remove (patience);
        microphone.stop ();
        if (cancel.is_cancelled ()) throw new IOError.CANCELLED ("Cancelled");
        if (heard_nothing || recorded == 0) {
            recognition.close ();
            return "";
        }
        return Marble.Speech.clean (yield recognition.recognise (recording[0:recorded], cancel));
    }

    private void take (float[] samples) {
        var room = int.min (samples.length, recording.length - recorded);
        if (room > 0) Memory.copy (&recording[recorded], samples, room * sizeof (float));
        recorded += room;
        double sum = 0;
        foreach (var s in samples) sum += (double) s * s;
        level (samples.length > 0 ? double.min (1.0, Math.sqrt (sum / samples.length) * 8) : 0);
        var state = endpoint.feed (samples);
        if (recorded >= recording.length) finish ();
        else if (!held && state != Marble.Speech.Heard.LISTENING) {
            heard_nothing = state == Marble.Speech.Heard.NOTHING;
            finish ();
        }
    }

    /** The talk key was let go */
    public void release () {
        if (get_monotonic_time () - began < TAP) held = false;
        else finish ();
    }

    public void stop () {
        cancel.cancel ();
        finish ();
    }

    private void finish () {
        if (resume == null) return;
        var next = (owned) resume;
        resume = null;
        Idle.add ((owned) next);
    }
}
