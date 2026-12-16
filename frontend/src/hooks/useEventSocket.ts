import { useCallback, useEffect, useRef, useState } from 'react';
import { buildEventsWsUrl } from '../api/client';
import type { WsConnectionState, WsEventMessage } from '../types/api';

export interface LoggedWsEvent extends WsEventMessage {
  id: number;
  receivedAt: string;
}

const MAX_EVENTS = 200;

export function useEventSocket(onEvent?: (msg: WsEventMessage) => void) {
  const [wsState, setWsState] = useState<WsConnectionState>('connecting');
  const [events, setEvents] = useState<LoggedWsEvent[]>([]);
  const onEventRef = useRef(onEvent);
  onEventRef.current = onEvent;

  const socketRef = useRef<WebSocket | null>(null);
  const reconnectTimerRef = useRef<number | null>(null);
  const seqRef = useRef(1);
  const unmountedRef = useRef(false);
  const attemptsRef = useRef(0);

  const connect = useCallback(() => {
    if (unmountedRef.current) return;
    if (reconnectTimerRef.current !== null) {
      window.clearTimeout(reconnectTimerRef.current);
      reconnectTimerRef.current = null;
    }
    if (socketRef.current) {
      socketRef.current.close();
      socketRef.current = null;
    }

    setWsState(attemptsRef.current > 0 ? 'reconnecting' : 'connecting');

    try {
      const ws = new WebSocket(buildEventsWsUrl());
      socketRef.current = ws;

      ws.onopen = () => {
        attemptsRef.current = 0;
        setWsState('connected');
      };

      ws.onmessage = (evt) => {
        try {
          const parsed = JSON.parse(String(evt.data)) as WsEventMessage;
          const entry: LoggedWsEvent = {
            ...parsed,
            id: seqRef.current++,
            receivedAt: new Date().toLocaleTimeString(),
          };
          setEvents((prev) => [entry, ...prev].slice(0, MAX_EVENTS));
          onEventRef.current?.(parsed);
        } catch {
          // Ignore malformed frame
        }
      };

      ws.onerror = () => {
        // Closed handler triggers reconnect
      };

      ws.onclose = () => {
        if (unmountedRef.current) return;
        setWsState('disconnected');
        const delayMs = Math.min(4000, 600 + attemptsRef.current * 500);
        attemptsRef.current += 1;
        reconnectTimerRef.current = window.setTimeout(() => {
          connect();
        }, delayMs);
      };
    } catch {
      setWsState('disconnected');
    }
  }, []);

  useEffect(() => {
    unmountedRef.current = false;
    connect();
    return () => {
      unmountedRef.current = true;
      if (reconnectTimerRef.current !== null) {
        window.clearTimeout(reconnectTimerRef.current);
      }
      if (socketRef.current) {
        socketRef.current.close();
        socketRef.current = null;
      }
    };
  }, [connect]);

  const clearEvents = useCallback(() => {
    setEvents([]);
  }, []);

  return {
    wsState,
    events,
    clearEvents,
    reconnect: connect,
  };
}
