-module(station_db).

-include_lib("vasp/include/station.hrl").

-export([start/0, stop/0, get_station/1, get_station_url/1, set_station/2, delete_station/1]).
-export([list_stations/0, list_order/0, next_number/1, previous_number/1, check_admin/2]).

%%% ---------------------------- PUBLIC FUNCTIONS ----------------------------

%% @doc Initializes and starts Mnesia, creates necessary tables.
-spec start() -> ok.

start() ->
    mnesia:create_schema([node()]),
    mnesia:start(),
    mnesia:change_table_copy_type(schema, node(), disc_copies),
    mnesia:create_table(station, [
        {disc_copies, [node()]},
        {attributes, record_info(fields, station)}
    ]),
    mnesia:create_table(station_order, [
        {disc_copies, [node()]},
        {attributes, record_info(fields, station_order)}
    ]),
    mnesia:create_table(admin_user, [
        {disc_copies, [node()]},
        {attributes, record_info(fields, admin_user)}
    ]),
    ok.

%% @doc Stops Mnesia.
-spec stop() -> ok.

stop() ->
    mnesia:stop().

%% @doc Gets a station by number.
-spec get_station(binary()) -> {ok, #station{}} | not_found.

get_station(Num) ->
    case mnesia:transaction(fun() -> mnesia:read(station, Num) end) of
        {atomic, [Rec]} -> {ok, Rec};
        _ -> not_found
    end.

%% @doc Returns only the station stream URL.
-spec get_station_url(binary()) -> {ok, binary()} | not_found.

get_station_url(Num) ->
    case get_station(Num) of
        {ok, #station{stream_url = Url}} -> {ok, Url};
        _ -> not_found
    end.


%% @doc Saves a station. If the number is new, it's added to the order list.
-spec set_station(binary(), binary()) -> ok | {aborted, term()}.

set_station(Num, Url) ->
    Res = mnesia:transaction(fun() ->
        mnesia:write(#station{number = Num, stream_url = Url})
    end),
    case Res of
        {atomic, ok} ->
            All = list_order_raw(),
            case lists:keyfind(Num, 2, All) of
                false ->
                    Pos = 1 + length(All),
                    mnesia:transaction(fun() ->
                        mnesia:write(#station_order{position = Pos, number = Num})
                    end);
                _ -> ok
            end,
            ok;
        E -> E
    end.

%% @doc Deletes a station and adjusts the order.
-spec delete_station(binary()) -> ok | {error, term()}.

delete_station(Num) ->
    Fun = fun() ->
        mnesia:delete({station, Num}),
        case mnesia:match_object(#station_order{position = '_', number = Num}) of
            [Order|_] ->
                DeletedPosition = Order#station_order.position,
                mnesia:delete_object(Order),
                AllOrders = mnesia:match_object(#station_order{position = '_', number = '_'}),
                lists:foreach(fun mnesia:delete_object/1, AllOrders),
                Sorted = lists:sort(fun(A,B) -> A#station_order.position < B#station_order.position end, AllOrders),
                lists:foreach(
                    fun(O) ->
                        case O#station_order.number =:= Num of
                            true -> ok;
                            false ->
                                NewPos = case O#station_order.position > DeletedPosition of
                                    true -> O#station_order.position - 1;
                                    false -> O#station_order.position
                                end,
                                mnesia:write(#station_order{
                                    position = NewPos,
                                    number = O#station_order.number
                                })
                        end
                    end,
                    Sorted
                );
            [] -> ok
        end
    end,
    case mnesia:transaction(Fun) of
        {atomic, ok} -> ok;
        {aborted, Reason} -> {error, Reason}
    end.

%% @doc Returns a list of all stations as {Number, Url} pairs.
-spec list_stations() -> [{binary(), binary()}].

list_stations() ->
    {atomic, Recs} = mnesia:transaction(fun() ->
        mnesia:match_object(#station{number = '_', stream_url = '_'})
    end),
    [{R#station.number, R#station.stream_url} || R <- Recs].


%% @doc Returns the station order list as {Position, Number}.
-spec list_order() -> [{integer(), binary()}] | {error, term()}.

list_order() ->
    Fun = fun() ->
        mnesia:match_object(#station_order{position = '_', number = '_'})
    end,
    case mnesia:transaction(Fun) of
        {atomic, Res} ->
            Ordered = lists:sort(fun(A,B) -> A#station_order.position < B#station_order.position end, Res),
            [{integer_to_binary(R#station_order.position), R#station_order.number} || R <- Ordered];
        {aborted, Reason} -> {error, Reason}
    end.

%% @doc Returns the next station number in circular order.
-spec next_number(binary()) -> binary() | {error, term()}.

next_number(Num) ->
    case shift_number(Num, next) of
        {ok, N} -> {ok, N};
        Err -> Err
    end.

%% @doc Returns the previous station number in circular order.
-spec previous_number(binary()) -> binary() | {error, term()}.

previous_number(Num) ->
    case shift_number(Num, prev) of
        {ok, N} -> {ok, N};
        Err -> Err
    end.


%% @doc Checks administrator login and password.
-spec check_admin(binary(), binary()) -> boolean().

check_admin(Login, Pass) ->
    case mnesia:transaction(fun() -> mnesia:read(admin_user, Login) end) of
        {atomic, [#admin_user{password = Pass}]} -> true;
        _ -> false
    end.

%%% ---------------------------- INTERNAL FUNCTIONS ----------------------------

shift_number(Num, Dir) ->
    Pos = pos_of(Num),
    case Pos of
        undefined -> {error, not_found};
        _ ->
            case mnesia:transaction(fun() ->
                mnesia:match_object(#station_order{position = '_', number = '_'})
            end) of
                {atomic, Orders} ->
                    Sorted = lists:sort(fun(A,B) -> A#station_order.position < B#station_order.position end, Orders),
                    Numbers = [O#station_order.number || O <- Sorted],
                    Len = length(Numbers),
                    case lists:member(Num, Numbers) of
                        true ->
                            Index = find_index(Num, Numbers),
                            ShiftedIndex = case Dir of
                                next -> (Index rem Len) + 1;
                                prev -> ((Index + Len - 2) rem Len) + 1
                            end,
                            {ok, lists:nth(ShiftedIndex, Numbers)};
                        false -> {error, not_found}
                    end;
                _ -> {error, transaction_failed}
            end
    end.

list_order_raw() ->
    {atomic, Os} = mnesia:transaction(fun() ->
        mnesia:match_object(#station_order{position = '_', number = '_'})
    end),
    [{O#station_order.position, O#station_order.number} || O <- Os].

pos_of(Num) ->
    case mnesia:transaction(fun() ->
        mnesia:match_object(#station_order{position = '_', number = Num})
    end) of
        {atomic, [#station_order{position = P}]} -> P;
        _ -> undefined
    end.

find_index(Num, List) ->
    find_index(Num, List, 1).

find_index(_, [], _) -> 0;
find_index(Num, [Num|_], N) -> N;
find_index(Num, [_|T], N) -> find_index(Num, T, N+1).
