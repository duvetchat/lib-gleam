%% Reading an answer the API gave with a 2xx: a model's decoder that finds a
%% field missing or of the wrong type panics, and an answer that doesn't read
%% is the caller's failure to report, not a crash (Dart's
%% DuvetMalformedAnswerException, which catches what its reader throws).
-module(duvet_answer_ffi).

-export([rescue/1]).

rescue(Read) ->
    try
        {ok, Read()}
    catch
        error:#{gleam_error := _, message := Message} when is_binary(Message) ->
            {error, Message};
        error:Reason ->
            {error, unicode:characters_to_binary(io_lib:format("~0p", [Reason]))}
    end.
