/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/*
 * The microphone and the speakers. The sound stays in memory: nothing is written to disk. ORBY_AUDIO_SOURCE and
 * ORBY_AUDIO_SINK replace the devices with other GStreamer elements, for tests.
 */
class Orby.Microphone : Object {
    private Gst.Pipeline? pipeline = null;
    private Gst.App.Sink sink;
    private uint poll = 0;
    private int64 not_before = 0;
    // How long devices are given to come back before the microphone is opened again
    private const int64 SETTLE = 3 * TimeSpan.SECOND;

    public signal void heard (float[] samples);
    public signal void failed (string why);

    public bool running { get { return pipeline != null; } }

    /*
     * Lets go of the microphone for a moment, after it failed or the devices changed. A recording kept across a device
     * that is unplugged and plugged in again can end up with two inputs mixed, which the wake word is not heard in.
     */
    public void settle () {
        stop ();
        not_before = get_monotonic_time () + SETTLE;
    }

    public bool start () {
        if (pipeline != null || get_monotonic_time () < not_before) return true;
        var source = Environment.get_variable ("ORBY_AUDIO_SOURCE");
        if (source == null) {
            // The role lights the panel's microphone indicator, as for any recording
            source = Gst.ElementFactory.find ("pipewiresrc") != null
                ? "pipewiresrc client-name=Orby stream-properties=\"p,media.role=Production\"" : "autoaudiosrc";
        }
        try {
            pipeline = (Gst.Pipeline) Gst.parse_launch (
                source + " ! audioconvert ! audioresample ! appsink name=sink sync=false "
                + "caps=audio/x-raw,format=F32LE,layout=interleaved,channels=1,rate=16000");
        } catch (Error e) {
            warning ("Could not record: %s", e.message);
            return false;
        }
        sink = (Gst.App.Sink) pipeline.get_by_name ("sink");
        if (pipeline.set_state (Gst.State.PLAYING) == Gst.StateChangeReturn.FAILURE) {
            stop ();
            return false;
        }
        poll = Timeout.add (30, on_poll);
        return true;
    }

    private bool on_poll () {
        var error = pipeline.get_bus ().pop_filtered (Gst.MessageType.ERROR);
        if (error != null) {
            Error e;
            string details;
            error.parse_error (out e, out details);
            warning ("Could not record: %s", e.message);
            poll = 0;
            stop ();
            failed (e.message);
            return Source.REMOVE;
        }
        // A listener may stop the microphone while taking what it gave
        while (sink != null) {
            var sample = sink.try_pull_sample (0);
            if (sample == null) break;
            Gst.MapInfo map;
            var buffer = sample.get_buffer ();
            if (!buffer.map (out map, Gst.MapFlags.READ)) continue;
            unowned float[] raw = (float[]) map.data;
            raw.length = (int) (map.size / sizeof (float));
            float[] copy = raw;
            buffer.unmap (map);
            heard (copy);
        }
        if (pipeline == null) {
            poll = 0;
            return Source.REMOVE;
        }
        return Source.CONTINUE;
    }

    public void stop () {
        if (poll != 0) {
            Source.remove (poll);
            poll = 0;
        }
        if (pipeline != null) {
            pipeline.set_state (Gst.State.NULL);
            pipeline = null;
            sink = null;
        }
    }
}

class Orby.Player : Object {
    private Gst.Pipeline? pipeline = null;
    private uint poll = 0;
    private SourceFunc? done = null;

    /** Plays the samples and returns when they have been heard, or stop () was called */
    public async void play (float[] samples, int rate, double volume) {
        stop ();
        var sink = Environment.get_variable ("ORBY_AUDIO_SINK") ?? "autoaudiosink";
        try {
            pipeline = (Gst.Pipeline) Gst.parse_launch (
                "appsrc name=source format=time caps=audio/x-raw,format=F32LE,layout=interleaved,channels=1,rate=%d".printf (rate)
                + " ! audioconvert ! audioresample ! volume name=volume ! " + sink);
        } catch (Error e) {
            warning ("Could not play: %s", e.message);
            return;
        }
        pipeline.get_by_name ("volume").set ("volume", volume);
        var source = (Gst.App.Src) pipeline.get_by_name ("source");
        var bytes = new uint8[samples.length * sizeof (float)];
        Memory.copy (bytes, samples, bytes.length);
        var buffer = new Gst.Buffer.wrapped ((owned) bytes);
        buffer.pts = 0;
        buffer.duration = (uint64) samples.length * Gst.SECOND / rate;
        pipeline.set_state (Gst.State.PLAYING);
        source.push_buffer ((owned) buffer);
        source.end_of_stream ();
        done = play.callback;
        poll = Timeout.add (50, () => {
            var message = pipeline.get_bus ().pop_filtered (Gst.MessageType.EOS | Gst.MessageType.ERROR);
            if (message == null) return Source.CONTINUE;
            poll = 0;
            stop ();
            return Source.REMOVE;
        });
        yield;
    }

    public void stop () {
        if (poll != 0) {
            Source.remove (poll);
            poll = 0;
        }
        if (pipeline != null) {
            pipeline.set_state (Gst.State.NULL);
            pipeline = null;
        }
        if (done != null) {
            var resume = (owned) done;
            done = null;
            Idle.add ((owned) resume);
        }
    }
}
