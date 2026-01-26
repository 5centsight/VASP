FROM erlang:21-alpine

RUN apk add --no-cache ffmpeg git make
WORKDIR /app

COPY . .

EXPOSE 5050/udp

CMD ["/bin/bash"]