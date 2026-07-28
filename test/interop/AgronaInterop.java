/*
 * Copyright 2014-2025 Real Logic Limited.
 * Copyright 2026 Darryl Gamroth
 * SPDX-License-Identifier: Apache-2.0
 */

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.MappedByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.concurrent.atomic.AtomicLong;

import org.agrona.concurrent.UnsafeBuffer;
import org.agrona.concurrent.status.AtomicCounter;
import org.agrona.concurrent.status.CountersManager;
import org.agrona.concurrent.status.CountersReader;

public final class AgronaInterop
{
    private static final int CAPACITY = 6;
    private static final int METADATA_BYTES =
        CAPACITY * CountersReader.METADATA_LENGTH;
    private static final int VALUES_BYTES =
        CAPACITY * CountersReader.COUNTER_LENGTH;
    private static final int TOTAL_BYTES = METADATA_BYTES + VALUES_BYTES;

    private AgronaInterop()
    {
    }

    public static void main(final String[] arguments) throws Exception
    {
        if (arguments.length != 3)
        {
            throw new IllegalArgumentException(
                "usage: AgronaInterop generate|validate file expected-byte-order");
        }
        require(
            ByteOrder.nativeOrder().toString().equals(arguments[2]),
            "Java and Julia byte orders differ");

        final Path path = Path.of(arguments[1]);
        if ("generate".equals(arguments[0]))
        {
            generate(path);
        }
        else if ("validate".equals(arguments[0]))
        {
            validate(path);
        }
        else
        {
            throw new IllegalArgumentException("unknown mode: " + arguments[0]);
        }
    }

    private static void generate(final Path path) throws IOException
    {
        try (FileChannel channel = FileChannel.open(
            path,
            StandardOpenOption.CREATE,
            StandardOpenOption.READ,
            StandardOpenOption.WRITE,
            StandardOpenOption.TRUNCATE_EXISTING))
        {
            channel.truncate(TOTAL_BYTES);
            final MappedByteBuffer mapped =
                channel.map(FileChannel.MapMode.READ_WRITE, 0, TOTAL_BYTES);
            final UnsafeBuffer metadata =
                new UnsafeBuffer(mapped, 0, METADATA_BYTES);
            final UnsafeBuffer values =
                new UnsafeBuffer(mapped, METADATA_BYTES, VALUES_BYTES);
            final AtomicLong nowMs = new AtomicLong(1_234L);
            final CountersManager manager =
                new CountersManager(
                    metadata,
                    values,
                    java.nio.charset.StandardCharsets.UTF_8,
                    nowMs::get,
                    55L);

            final int first = manager.allocate(
                "java-alpha",
                7,
                key -> key.putLong(0, 0x1122334455667788L));
            manager.setCounterValue(first, 42L);
            manager.setCounterRegistrationId(first, 1_001L);
            manager.setCounterOwnerId(first, 2_002L);
            manager.setCounterReferenceId(first, 3_003L);

            final int maximum = manager.allocate(
                "x".repeat(CountersReader.MAX_LABEL_LENGTH),
                -5,
                key -> key.setMemory(
                    0, CountersReader.MAX_KEY_LENGTH, (byte)0xA5));
            manager.setCounterValue(maximum, -42L);
            manager.setCounterRegistrationId(maximum, -1_001L);
            manager.setCounterOwnerId(maximum, -2_002L);
            manager.setCounterReferenceId(maximum, -3_003L);

            final int reuseCandidate = manager.allocate("old", 99);
            manager.setCounterValue(reuseCandidate, 77L);
            manager.setCounterRegistrationId(reuseCandidate, 88L);
            manager.setCounterOwnerId(reuseCandidate, 89L);
            manager.setCounterReferenceId(reuseCandidate, 90L);
            manager.free(reuseCandidate);
            nowMs.set(1_289L);
            require(
                manager.allocate("java-reused", 55) == reuseCandidate,
                "Java reuse");

            final int reclaimed = manager.allocate(
                "java-reclaimed",
                99,
                key -> key.setMemory(
                    0, CountersReader.MAX_KEY_LENGTH, (byte)0x5A));
            manager.setCounterValue(reclaimed, 177L);
            manager.setCounterRegistrationId(reclaimed, 188L);
            manager.free(reclaimed);

            final UnsafeBuffer malformedLabel =
                new UnsafeBuffer(new byte[]
                {
                    (byte)0xED, (byte)0xA0, (byte)0x80
                });
            require(
                manager.allocate(
                    101, null, 0, 0, malformedLabel, 0, malformedLabel.capacity()) == 4,
                "Java malformed-label allocation");
            mapped.force();
        }
    }

    private static void validate(final Path path) throws IOException
    {
        try (FileChannel channel = FileChannel.open(
            path, StandardOpenOption.READ, StandardOpenOption.WRITE))
        {
            require(channel.size() == TOTAL_BYTES, "Julia region length");
            final MappedByteBuffer mapped =
                channel.map(FileChannel.MapMode.READ_WRITE, 0, TOTAL_BYTES);
            final UnsafeBuffer metadata =
                new UnsafeBuffer(mapped, 0, METADATA_BYTES);
            final UnsafeBuffer values =
                new UnsafeBuffer(mapped, METADATA_BYTES, VALUES_BYTES);
            final CountersReader reader =
                new CountersReader(metadata, values);

            require(reader.maxCounterId() == 5, "capacity");
            require(
                reader.getCounterState(0) == CountersReader.RECORD_ALLOCATED,
                "allocated state");
            require(reader.getCounterTypeId(0) == 17, "type");
            require(reader.getCounterValue(0) == 142L, "value");
            require(
                reader.getCounterRegistrationId(0) == 1_101L,
                "registration");
            require(reader.getCounterOwnerId(0) == 2_202L, "owner");
            require(reader.getCounterReferenceId(0) == 3_303L, "reference");
            require(reader.getCounterLabel(0).equals("julia-alpha"), "label");
            require(
                metadata.getLong(CountersReader.KEY_OFFSET) ==
                0x2233445566778899L,
                "key");

            require(
                reader.getCounterState(1) == CountersReader.RECORD_ALLOCATED,
                "maximum state");
            require(reader.getCounterTypeId(1) == -15, "maximum type");
            require(
                reader.getCounterLabel(1).length() ==
                CountersReader.MAX_LABEL_LENGTH,
                "maximum label");
            final int maximumKeyOffset =
                CountersReader.metaDataOffset(1) + CountersReader.KEY_OFFSET;
            for (int index = 0; index < CountersReader.MAX_KEY_LENGTH; index++)
            {
                require(
                    metadata.getByte(maximumKeyOffset + index) == (byte)0xA6,
                    "maximum key");
            }

            require(
                reader.getCounterState(2) == CountersReader.RECORD_ALLOCATED,
                "reused state");
            require(reader.getCounterTypeId(2) == 23, "reused type");
            require(reader.getCounterValue(2) == 0L, "reused value reset");
            require(
                reader.getCounterRegistrationId(2) == 0L,
                "reused registration reset");
            require(reader.getCounterOwnerId(2) == 0L, "reused owner reset");
            require(
                reader.getCounterReferenceId(2) == 0L,
                "reused reference reset");
            require(
                reader.getCounterLabel(2).equals("julia-reused"),
                "reused label");

            require(
                reader.getCounterState(3) == CountersReader.RECORD_RECLAIMED,
                "reclaimed state");
            require(
                reader.getFreeForReuseDeadline(3) == 2_110L,
                "reclaimed deadline");
            final int reclaimedKeyOffset =
                CountersReader.metaDataOffset(3) + CountersReader.KEY_OFFSET;
            for (int index = 0; index < CountersReader.MAX_KEY_LENGTH; index++)
            {
                require(
                    metadata.getByte(reclaimedKeyOffset + index) == 0,
                    "reclaimed key");
            }
            require(
                reader.getCounterState(4) == CountersReader.RECORD_ALLOCATED,
                "malformed label state");
            require(
                reader.getCounterLabel(4).equals("\uFFFD"),
                "OpenJDK malformed UTF-8 replacement");
            require(
                reader.getCounterState(5) == CountersReader.RECORD_UNUSED,
                "first unused state");

            final AtomicCounter counter = new AtomicCounter(values, 0);
            require(counter.increment() == 142L, "Java atomic increment");
            mapped.force();
        }
    }

    private static void require(
        final boolean condition, final String description)
    {
        if (!condition)
        {
            throw new AssertionError(
                "Agrona interoperability failed: " + description);
        }
    }
}
