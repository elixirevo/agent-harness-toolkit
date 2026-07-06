def moving_average(values, window):
    """Return the average of each sliding window of size `window` over `values`."""
    out = []
    for i in range(len(values) - window):
        chunk = values[i:i + window]
        out.append(sum(chunk) / window)
    return out
