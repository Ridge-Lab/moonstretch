///|
test "bridge json run handles valid requests and recoverable errors" {
  let req : Json = {
    "sample_rate": 8000,
    "channels": 1,
    "tempo": 0.75,
    "pitch_semitones": 2.0,
    "rate": 1.0,
    "chunk_frames": 128,
    "samples": Json::array(Array::make(400, Json::number(0.1))),
  }
  let parsed = @json.parse(@bridge.run(req.stringify()))
  match parsed {
    Object(obj) => {
      assert_eq(obj.get("error"), None)
      assert_eq(obj.get("sample_rate"), Some(Json::number(8000.0)))
      assert_eq(obj.get("channels"), Some(Json::number(1.0)))
      match obj.get("samples") {
        Some(Array(items)) => assert_eq(items.length(), 533)
        _ => fail("expected output samples array")
      }
    }
    _ => fail("expected JSON object response")
  }
  for
    bad in [
      "not json", "[]", "{\"sample_rate\": 8000, \"channels\": 1, \"samples\": [0.0], \"chunk_frames\": 0}",
      "{\"sample_rate\": 4000, \"channels\": 1, \"samples\": [0.0]}", "{\"sample_rate\": 8000, \"channels\": 1, \"samples\": [\"bad\"]}",
    ] {
    match @json.parse(@bridge.run(bad)) {
      Object(obj) =>
        match obj.get("error") {
          Some(String(msg)) => assert_true(msg.length() > 0)
          _ => fail("expected error message for invalid request")
        }
      _ => fail("expected JSON object error response")
    }
  }
}

///|
test "bridge live, fixed, pcm, wav and bpm entry points work across backends" {
  let pcm = FixedArray::makei(400, i => (i % 17 - 8).to_double() * 0.05)
  let fixed = @bridge.transform_pcm(pcm, 8000, 1, 0.8, 0.0, 1.0)
  assert_eq(fixed.length(), 500)
  let speech = @bridge.transform_pcm_quality(
    pcm, 8000, 1, 0.8, 0.0, 1.0, "speech",
  )
  assert_eq(speech.length(), 500)

  let wav_bytes = @bridge.encode_wav(pcm, 8000, 1)
  let decoded = @bridge.wav_decode(wav_bytes)
  assert_eq(@bridge.wav_sample_rate(decoded), 8000)
  assert_eq(@bridge.wav_channels(decoded), 1)
  assert_eq(@bridge.wav_samples(decoded).length(), 400)
  let wav_out = @bridge.transform_wav(wav_bytes, 1.0, 0.0, 1.0)
  assert_eq(wav_out.length(), wav_bytes.length())

  let fixed_fifo = @bridge.fixed_create(8000, 1, 0.8, 0.0, 1.0, "balanced")
  @bridge.live_put(fixed_fifo, pcm)
  @bridge.live_finish(fixed_fifo)
  let drained = @bridge.live_read(fixed_fifo, 1000)
  assert_eq(drained.length(), 500)

  let live_fifo = @bridge.live_create(8000, 1, 1.0, 0.0, 1.0, "speech")
  @bridge.live_put(live_fifo, pcm)
  @bridge.live_set_controls(live_fifo, 0.75, 2.0, 1.0)
  @bridge.live_put(live_fifo, pcm)
  @bridge.live_finish(live_fifo)
  match @json.parse(@bridge.live_stats(live_fifo)) {
    Object(obj) => {
      assert_eq(obj.get("input_frames"), Some(Json::number(800.0)))
      assert_eq(obj.get("tempo"), Some(Json::number(0.75)))
      assert_eq(obj.get("pitch"), Some(Json::number(2.0)))
    }
    _ => fail("expected stats JSON object")
  }
  @bridge.live_clear(live_fifo)
  match @json.parse(@bridge.live_stats(live_fifo)) {
    Object(obj) => assert_eq(obj.get("input_frames"), Some(Json::number(0.0)))
    _ => fail("expected cleared stats JSON object")
  }

  // Silence has no periodic beat and must return JSON null.
  assert_eq(
    @bridge.analyze_bpm(FixedArray::make(8000, 0.0), 8000, 1, 60.0, 200.0),
    "null",
  )
}
