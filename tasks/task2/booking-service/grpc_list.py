import json
import os
import sys
import grpc
from google.protobuf.json_format import MessageToDict
import booking_pb2 as pb
import booking_pb2_grpc as rpc

with grpc.insecure_channel(os.getenv("BOOKING_GRPC", "booking-service:9090")) as channel:
    reply = rpc.BookingServiceStub(channel).ListBookings(
        pb.BookingListRequest(user_id=sys.argv[1] if len(sys.argv) > 1 else ""), timeout=10
    )
    print(json.dumps(MessageToDict(reply, preserving_proto_field_name=True,
                                   always_print_fields_with_no_presence=True),
                     ensure_ascii=False, indent=2))
